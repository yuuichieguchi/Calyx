//! libgvt: C ABI shim exposing a narrow slice of ghostty-vt's Terminal
//! to the `vt-sys` Rust crate.
//!
//! Error contract at the C boundary: fallible functions return 0 on
//! success and a negative code on failure; Zig errors never cross as
//! errors or unwinding. A Zig panic (a bug, not an expected path) is
//! routed through the root panic handler below: it writes the message
//! to stderr and aborts the process instead of unwinding into Rust.

const std = @import("std");
const vt = @import("ghostty-vt");
// Second alias for scopes where `vt` is shadowed by the stream
// handler's mandatory `vt` method name.
const ghostty = vt;

/// Controlled abort for panics inside the shim or ghostty-vt. Unwinding
/// across the C boundary into Rust would be undefined behavior, so the
/// process dies loudly and predictably instead.
pub const panic = std.debug.FullPanic(gvtPanic);

/// Best-effort write to stderr via libc (Zig 0.17 removed std.posix.write;
/// the shim links libc). Errors and short writes are ignored: this runs
/// on the way to abort.
fn writeStderr(bytes: []const u8) void {
    _ = std.c.write(std.posix.STDERR_FILENO, bytes.ptr, bytes.len);
}

fn gvtPanic(msg: []const u8, first_trace_addr: ?usize) noreturn {
    _ = first_trace_addr;
    writeStderr("libgvt panic: ");
    writeStderr(msg);
    writeStderr("\n");
    std.process.abort();
}

/// All shim allocations (terminal, streams, out-buffers) use the C
/// allocator so buffers handed to the Rust side can be released by
/// `gvt_buffer_free` without threading an allocator handle through
/// the ABI.
const alloc = std.heap.c_allocator;

/// Negative return codes for the C ABI. Values mirror negated POSIX
/// errno numbers so they read sensibly in logs, without claiming real
/// errno semantics.
const err_invalid: i32 = -22;
const err_nomem: i32 = -12;
/// The VT stream failed to process fed bytes, allocation failure
/// included: ghostty 1.4 reports only a single failure flag (mirrors
/// -EPROTO). Kept in sync with `STREAM_ERROR_CODE` in
/// crates/vt/src/error.rs.
const err_stream: i32 = -71;

/// The stream type every GvtTerminal feeds through: ghostty's generic
/// VT stream dispatching into `RespondingHandler` below.
const GvtStream = vt.Stream(RespondingHandler);

/// Opaque handle backing `void*` on the C side.
const GvtTerminal = struct {
    terminal: vt.Terminal,

    /// Owns the VT parser state. Its handler holds pointers to this
    /// struct and to `terminal` above, so a GvtTerminal must stay at
    /// its heap address for its whole lifetime (never copied by value).
    stream: GvtStream,

    /// The caller's scrollback byte budget. ghostty-vt receives the
    /// same value but only prunes at whole-page granularity, and one
    /// standard page holds hundreds of rows at typical widths, so the
    /// shim enforces the budget row-wise via `enforceScrollbackBudget`.
    max_scrollback_bytes: u32,

    /// Responder for detached-mode query replies (DSR/DA1/DECRQM).
    /// When unset, queries are silently ignored, matching P1 behavior.
    responder_ctx: ?*anyopaque = null,
    responder: ?gvt_responder_fn = null,

    /// Whether at least one byte has ever been handed to the VT parser.
    /// A terminal that has never been fed has no state to reconstruct,
    /// so its replay is empty and a pane attaching to it keeps what its
    /// host wrote before (on macOS the `login(1)` banner), the way a
    /// Ghostty pane keeps that banner above the shell's first output.
    /// `resize` and a zero-length feed do not count.
    fed: bool = false,

    /// Trims the oldest history rows once the scrollback exceeds the
    /// byte budget, approximating each row's cost by its cell array
    /// plus row header at the current width (styles and grapheme data
    /// are not counted). Recomputed per call so it tracks resizes.
    fn enforceScrollbackBudget(self: *GvtTerminal) void {
        const primary = self.terminal.screens.get(.primary) orelse return;
        const row_bytes = @as(usize, self.terminal.cols) * @sizeOf(vt.Cell) +
            @sizeOf(vt.page.Row);
        const budget_rows = self.max_scrollback_bytes / row_bytes;
        const history = primary.pages.total_rows -| @as(usize, self.terminal.rows);
        if (history <= budget_rows) return;
        const excess = history - budget_rows;
        // `eraseHistory` always starts at the top of the history area, so
        // this erases the same rows 0..excess-1 the former
        // `eraseRows(.{ .history = .{} }, ...)` call did.
        primary.eraseHistory(.{ .history = .{ .y = @intCast(excess - 1) } });
    }
};

fn fromHandle(t: ?*anyopaque) ?*GvtTerminal {
    return @ptrCast(@alignCast(t orelse return null));
}

/// Stream handler that answers query-class actions (which need a write
/// path back to the application) through the registered responder, and
/// delegates every state-modifying action to ghostty's ReadonlyHandler
/// unchanged. Response strings mirror ghostty's own StreamHandler
/// (src/termio/stream_handler.zig) so a detached session sees the same
/// terminal identity it would when attached.
const RespondingHandler = struct {
    inner: ghostty.TerminalStream.Handler,
    owner: *GvtTerminal,

    pub fn deinit(self: *RespondingHandler) void {
        self.inner.deinit();
    }

    pub fn vt(
        self: *RespondingHandler,
        comptime action: ghostty.StreamAction.Tag,
        value: ghostty.StreamAction.Value(action),
    ) void {
        switch (action) {
            .device_status => self.deviceStatus(value.request),
            .device_attributes => self.deviceAttributes(value),
            .request_mode => self.requestMode(value.mode),
            .request_mode_unknown => self.requestModeUnknown(value),
            .kitty_keyboard_query => self.kittyKeyboardQuery(),
            .xtversion => self.xtversion(),
            // DEC mode 2033 announces visibility the moment it is
            // enabled (as ghostty does); the mode itself is still set
            // by the inner handler.
            .set_mode => {
                if (value.mode == .report_visibility) self.respond(not_visible_report);
                self.inner.vt(action, value);
            },
            // XTRESTORE writes the saved value back and ghostty's
            // setMode then runs for it, so a restored-enabled 2033
            // reports too (stream_terminal.zig `.restore_mode`). The
            // inner handler restores first; the report keys off the
            // value now in effect, enabled or not.
            .restore_mode => {
                self.inner.vt(action, value);
                if (value.mode == .report_visibility and
                    self.inner.terminal.modes.get(.report_visibility))
                {
                    self.respond(not_visible_report);
                }
            },
            .size_report => self.sizeReport(value),
            // Color operations both mutate state (set/reset -> inner)
            // and answer queries (-> responder); intercept for the
            // queries, then delegate the whole action unchanged.
            .color_operation => {
                self.colorQueries(&value);
                self.inner.vt(action, value);
            },
            else => self.inner.vt(action, value),
        }
    }

    /// `CSI ? 999 ; 2 n`: a session whose responder is registered has no
    /// client attached, so it is never visible.
    const not_visible_report = "\x1b[?999;2n";

    /// Cursor row/column as a report shows them: region-relative under
    /// origin mode, absolute otherwise (0-based).
    fn cursorReportPos(self: *RespondingHandler) struct { x: usize, y: usize } {
        const term = self.inner.terminal;
        const cursor = &term.screens.active.cursor;
        if (term.modes.get(.origin)) return .{
            .x = cursor.x -| term.scrolling_region.left,
            .y = cursor.y -| term.scrolling_region.top,
        };
        return .{ .x = cursor.x, .y = cursor.y };
    }

    fn respond(self: *RespondingHandler, bytes: []const u8) void {
        const responder = self.owner.responder orelse return;
        responder(self.owner.responder_ctx, bytes.ptr, bytes.len);
    }

    fn deviceStatus(self: *RespondingHandler, req: ghostty.device_status.Request) void {
        switch (req) {
            .operating_status => self.respond("\x1b[0n"),
            .cursor_position => {
                // With origin mode set, CPR reports region-relative
                // coordinates, mirroring ghostty's own handler.
                const pos = self.cursorReportPos();
                var buf: [32]u8 = undefined;
                const resp = std.fmt.bufPrint(
                    &buf,
                    "\x1b[{d};{d}R",
                    .{ pos.y + 1, pos.x + 1 },
                ) catch return;
                self.respond(resp);
            },
            // Requires host theme knowledge the shim doesn't have.
            .color_scheme => {},
            // DECXCPR adds a page number; ghostty has no page memory, so
            // it is always 1.
            .cursor_position_extended => {
                const pos = self.cursorReportPos();
                var buf: [32]u8 = undefined;
                const resp = std.fmt.bufPrint(
                    &buf,
                    "\x1b[?{d};{d};1R",
                    .{ pos.y + 1, pos.x + 1 },
                ) catch return;
                self.respond(resp);
            },
            // The responder is registered only while no client is
            // attached, so the session is not visible (ghostty's
            // device_status.zig encodes the same answer).
            .visibility => self.respond(not_visible_report),
        }
    }

    fn deviceAttributes(self: *RespondingHandler, req: ghostty.DeviceAttributeReq) void {
        switch (req) {
            // VT220 with color, like ghostty (clipboard access omitted:
            // the shim has no clipboard).
            .primary => self.respond("\x1b[?62;22c"),
            .secondary => self.respond("\x1b[>1;10;0c"),
            else => {},
        }
    }

    fn requestMode(self: *RespondingHandler, mode: ghostty.Mode) void {
        const tag: ghostty.modes.ModeTag = @bitCast(@intFromEnum(mode));
        const prefix: []const u8 = if (tag.ansi) "" else "?";
        const code: u8 = if (self.inner.terminal.modes.get(mode)) 1 else 2;
        var buf: [32]u8 = undefined;
        const resp = std.fmt.bufPrint(
            &buf,
            "\x1b[{s}{d};{d}$y",
            .{ prefix, tag.value, code },
        ) catch return;
        self.respond(resp);
    }

    fn kittyKeyboardQuery(self: *RespondingHandler) void {
        var buf: [32]u8 = undefined;
        const resp = std.fmt.bufPrint(&buf, "\x1b[?{d}u", .{
            self.inner.terminal.screens.active.kitty_keyboard.current().int(),
        }) catch return;
        self.respond(resp);
    }

    fn xtversion(self: *RespondingHandler) void {
        self.respond("\x1bP>|calyx-session (ghostty-vt)\x1b\\");
    }

    fn sizeReport(self: *RespondingHandler, style: ghostty.SizeReportStyle) void {
        switch (style) {
            // Text-area size in characters is the only variant the
            // shim can answer truthfully; pixel-based reports would
            // require a display it doesn't have.
            .csi_18_t => {
                const term = self.inner.terminal;
                var buf: [32]u8 = undefined;
                const resp = std.fmt.bufPrint(
                    &buf,
                    "\x1b[8;{d};{d}t",
                    .{ term.rows, term.cols },
                ) catch return;
                self.respond(resp);
            },
            // Text-area size again; like VTE, ghostty has no physical
            // screen size to report.
            .csi_19_t => {
                const term = self.inner.terminal;
                var buf: [32]u8 = undefined;
                const resp = std.fmt.bufPrint(
                    &buf,
                    "\x1b[9;{d};{d}t",
                    .{ term.rows, term.cols },
                ) catch return;
                self.respond(resp);
            },
            .csi_14_t, .csi_16_t, .csi_21_t => {},
        }
    }

    fn colorQueries(
        self: *RespondingHandler,
        value: *const ghostty.StreamAction.ColorOperation,
    ) void {
        var it = value.requests.constIterator(0);
        while (it.next()) |req| switch (req.*) {
            .query => |target| self.respondColorQuery(target, value.terminator),
            else => {},
        };
    }

    fn respondColorQuery(
        self: *RespondingHandler,
        target: ghostty.osc.color.Target,
        terminator: ghostty.osc.Terminator,
    ) void {
        const term = self.inner.terminal;
        var buf: [64]u8 = undefined;
        switch (target) {
            .palette => |idx| {
                const rgb = term.colors.palette.current[idx];
                const resp = std.fmt.bufPrint(
                    &buf,
                    "\x1b]4;{d};rgb:{x:0>4}/{x:0>4}/{x:0>4}{s}",
                    .{ idx, scale16(rgb.r), scale16(rgb.g), scale16(rgb.b), terminator.string() },
                ) catch return;
                self.respond(resp);
            },
            .dynamic => |dynamic| {
                // A headless terminal has no configured theme; when no
                // OSC 10/11/12 override was ever set, report a plain
                // white-on-black scheme rather than staying silent
                // (querying apps block on the answer). The cursor
                // falls back to the foreground color first, like
                // ghostty's own handler.
                const fg_fallback: ghostty.color.RGB = .{ .r = 0xff, .g = 0xff, .b = 0xff };
                const code: u8, const rgb: ghostty.color.RGB = switch (dynamic) {
                    .foreground => .{ 10, term.colors.foreground.get() orelse fg_fallback },
                    .background => .{ 11, term.colors.background.get() orelse .{ .r = 0, .g = 0, .b = 0 } },
                    .cursor => .{ 12, term.colors.cursor.get() orelse
                        term.colors.foreground.get() orelse fg_fallback },
                    else => return,
                };
                const resp = std.fmt.bufPrint(
                    &buf,
                    "\x1b]{d};rgb:{x:0>4}/{x:0>4}/{x:0>4}{s}",
                    .{ code, scale16(rgb.r), scale16(rgb.g), scale16(rgb.b), terminator.string() },
                ) catch return;
                self.respond(resp);
            },
            .special => {},
        }
    }

    fn requestModeUnknown(self: *RespondingHandler, raw: ghostty.StreamAction.RawMode) void {
        const prefix: []const u8 = if (raw.ansi) "" else "?";
        var buf: [32]u8 = undefined;
        const resp = std.fmt.bufPrint(
            &buf,
            "\x1b[{s}{d};0$y",
            .{ prefix, raw.mode },
        ) catch return;
        self.respond(resp);
    }
};

/// Caller-provided out-buffer pair, validated and zeroed up front so
/// every error path leaves it in a defined empty state.
const OutBuf = struct {
    ptr: *?[*]u8,
    len: *usize,

    fn init(out_ptr: ?*?[*]u8, out_len: ?*usize) ?OutBuf {
        const op = out_ptr orelse return null;
        const ol = out_len orelse return null;
        op.* = null;
        ol.* = 0;
        return .{ .ptr = op, .len = ol };
    }

    fn set(self: OutBuf, buf: []u8) void {
        self.ptr.* = buf.ptr;
        self.len.* = buf.len;
    }
};

pub export fn gvt_terminal_new(
    cols: u16,
    rows: u16,
    max_scrollback_bytes: u32,
) callconv(.c) ?*anyopaque {
    if (cols == 0 or rows == 0) return null;

    const self = alloc.create(GvtTerminal) catch return null;

    const terminal = vt.Terminal.init((vt.TinyIo.init).io(), alloc, .{
        .cols = cols,
        .rows = rows,
        // Passed through as-is: ghostty-vt's own unit for scrollback
        // is a byte budget.
        .max_scrollback_bytes = max_scrollback_bytes,
        // The replay carries no images, and the read-only handler of
        // ghostty 1.3.1 discarded APC. A zero limit makes 1.4 ignore
        // Kitty graphics the same way (storage disabled), and screens
        // created later inherit it.
        .kitty_image_storage_limit = 0,
    }) catch {
        alloc.destroy(self);
        return null;
    };

    self.* = .{
        .terminal = terminal,
        .stream = undefined,
        .max_scrollback_bytes = max_scrollback_bytes,
    };
    self.stream = .init(.{
        .allocator = alloc,
        .handler = .{
            .inner = .init(&self.terminal),
            .owner = self,
        },
    });
    return self;
}

pub export fn gvt_terminal_free(t: ?*anyopaque) callconv(.c) void {
    const self = fromHandle(t) orelse return;
    self.stream.deinit();
    self.terminal.deinit(alloc);
    alloc.destroy(self);
}

pub export fn gvt_terminal_feed(
    t: ?*anyopaque,
    bytes: ?[*]const u8,
    len: usize,
) callconv(.c) i32 {
    const self = fromHandle(t) orelse return err_invalid;
    if (len == 0) return 0;
    const b = bytes orelse return err_invalid;
    self.fed = true;
    // ghostty-vt >= 1.4 `nextSlice` no longer returns errors: the
    // handler absorbs them and sets a sticky `semantic_failure` flag
    // (stream_terminal.zig), which is raised for any failed VT action,
    // not only allocation failure. Clear it before each feed so it
    // reports this call only, and report it as a stream failure.
    self.stream.handler.inner.semantic_failure = false;
    self.stream.nextSlice(b[0..len]);
    self.enforceScrollbackBudget();
    if (self.stream.handler.inner.semantic_failure) return err_stream;
    return 0;
}

pub export fn gvt_terminal_resize(
    t: ?*anyopaque,
    cols: u16,
    rows: u16,
) callconv(.c) i32 {
    const self = fromHandle(t) orelse return err_invalid;
    if (cols == 0 or rows == 0) return err_invalid;
    self.terminal.resize(alloc, .{ .cols = cols, .rows = rows }) catch return err_nomem;
    self.enforceScrollbackBudget();
    return 0;
}

/// Drops every piece of state that belongs to the process that produced
/// the fed bytes, keeping only what the user sees: the primary screen's
/// rows, scrollback and cursor position.
///
/// The crash-restore seed feeds a dead process's raw output into a fresh
/// terminal, and a brand-new process will own the PTY from here on. Modes
/// the dead process turned on and never got to turn off (mouse tracking,
/// focus and color-scheme reports, bracketed paste, the alternate screen,
/// kitty keyboard flags, ...) must not reach that process's client, or the
/// shell would receive the reports as typed input.
///
/// Mirrors `Terminal.fullReset` except that the primary screen's content
/// and cursor survive. Leaves `fed` untouched: an empty seed keeps the
/// terminal never-fed (empty Replay).
pub export fn gvt_terminal_reset_for_new_process(t: ?*anyopaque) callconv(.c) i32 {
    const self = fromHandle(t) orelse return err_invalid;
    const term = &self.terminal;

    // Leave the alternate screen and drop it. The cursor the primary
    // screen already holds stays where the feed left it.
    term.screens.switchTo(.primary);
    term.screens.remove(term.screens.active.alloc, .alternate);

    // Modes (and XTSAVE slots) and terminal flags. `visible` and
    // `resize_pull_scrollback` are view/PTY configuration, not program
    // state, so they survive a reset just as in `fullReset`.
    term.modes.reset();
    term.flags = .{
        .visible = term.flags.visible,
        .resize_pull_scrollback = term.flags.resize_pull_scrollback,
        .xt_checksum = term.default_xt_checksum,
    };

    term.tabstops.reset(8);
    term.scrolling_region = .{
        .top = 0,
        .bottom = term.rows - 1,
        .left = 0,
        .right = term.cols - 1,
    };
    term.previous_char = null;
    term.title.clearRetainingCapacity();
    term.pwd.clearRetainingCapacity();
    term.glyph_glossary.clearAndFree(term.gpa());
    if (term.kitty_dnd) |dnd| {
        dnd.destroy(term.gpa());
        term.kitty_dnd = null;
    }
    term.status_display = .main;
    // After `modes.reset()`: it also settles the blinking mode.
    term.setCursorStyle(.default);
    term.mouse_shape = .text;
    term.colors.palette.resetAll();
    term.colors.foreground.override = null;
    term.colors.background.override = null;
    term.colors.cursor.override = null;

    const screen = term.screens.active;
    screen.endHyperlink();
    screen.cursor.style = .{};
    screen.manualStyleUpdate() catch unreachable;
    screen.cursor.protected = false;
    screen.cursor.pending_wrap = false;
    screen.cursor.semantic_content = .output;
    screen.cursor.semantic_content_clear_eol = false;
    screen.protected_mode = .off;
    screen.saved_cursor = null;
    screen.charset = .{};
    screen.kitty_keyboard = .{};
    screen.semantic_prompt = .disabled;
    screen.clearSelection();

    // A history file cut mid-sequence (kill -9, rotation) leaves the
    // parser inside an escape sequence that would swallow the new
    // process's first output. A fresh stream starts in the ground state.
    self.stream.deinit();
    self.stream = .init(.{
        .allocator = alloc,
        .handler = .{
            .inner = .init(&self.terminal),
            .owner = self,
        },
    });
    return 0;
}

/// Re-attach replay sequence (rebuilds this terminal's state on a blank
/// same-sized terminal). Buffer ownership passes to the caller, who must
/// release it via `gvt_buffer_free`.
pub export fn gvt_render_replay(
    t: ?*anyopaque,
    out_ptr: ?*?[*]u8,
    out_len: ?*usize,
) callconv(.c) i32 {
    const out = OutBuf.init(out_ptr, out_len) orelse return err_invalid;
    const self = fromHandle(t) orelse return err_invalid;
    // `OutBuf.init` already stored a null pointer and length 0, which
    // is the empty replay.
    if (!self.fed) return 0;
    const buf = renderReplayAlloc(&self.terminal) catch return err_nomem;
    out.set(buf);
    return 0;
}

/// True when `bytes` has no C0 control or DEL byte, i.e. it can sit
/// inside an OSC string without breaking the replay stream.
fn oscFramable(bytes: []const u8) bool {
    for (bytes) |c| {
        if (c < 0x20 or c == 0x7f) return false;
    }
    return true;
}

/// Builds the replay byte sequence (blank slate, colors, screen
/// content, modes, cursor position, and the cursor's OSC 133 semantic
/// state). Read-only over the terminal:
/// repeated calls must produce identical bytes and leave state intact.
///
/// ghostty's own TerminalFormatter with `Extra.all` is close to what we
/// need but emits tabstops and scrolling-region sequences *after* the
/// final CUP, both of which move the cursor. We compose the same
/// building blocks manually so the active screen's CUP lands last.
fn renderReplayAlloc(term: *const vt.Terminal) ![]u8 {
    var builder: std.Io.Writer.Allocating = .init(alloc);
    defer builder.deinit();
    const w = &builder.writer;

    // Known-blank slate even on a non-blank target terminal: RIS
    // restores default modes/screens/tabstops, 3J drops scrollback
    // (RIS alone keeps it). These bytes must stay identical to
    // `proto::BLANK_SLATE` in crates/proto/src/frame.rs (a daemon test
    // pins the Replay payload prefix to it). A never-fed terminal does
    // not reach this function: `gvt_render_replay` returns an empty
    // buffer for it.
    try w.writeAll("\x1bc\x1b[3J");

    // Palette entries modified via OSC 4, and dynamic fg/bg/cursor
    // color overrides (OSC 10/11/12). Diff-based on purpose (upstream's
    // palette extra dumps all 256 entries unconditionally).
    {
        const palette = &term.colors.palette;
        var it = palette.mask.iterator(.{});
        while (it.next()) |idx| {
            const rgb = palette.current[idx];
            try w.print(
                "\x1b]4;{d};rgb:{x:0>2}/{x:0>2}/{x:0>2}\x1b\\",
                .{ idx, rgb.r, rgb.g, rgb.b },
            );
        }
    }
    if (term.colors.foreground.override) |rgb| try w.print(
        "\x1b]10;rgb:{x:0>2}/{x:0>2}/{x:0>2}\x1b\\",
        .{ rgb.r, rgb.g, rgb.b },
    );
    if (term.colors.background.override) |rgb| try w.print(
        "\x1b]11;rgb:{x:0>2}/{x:0>2}/{x:0>2}\x1b\\",
        .{ rgb.r, rgb.g, rgb.b },
    );
    if (term.colors.cursor.override) |rgb| try w.print(
        "\x1b]12;rgb:{x:0>2}/{x:0>2}/{x:0>2}\x1b\\",
        .{ rgb.r, rgb.g, rgb.b },
    );

    // With the alternate screen engaged, rebuild the primary screen
    // first; the mode replay below then emits the matching alt-screen
    // mode set (?47/?1047/?1049), performing the switch on the target
    // before the alt content lands. The primary cursor is restored with
    // an absolute CUP: at this point in the byte stream the target
    // still has default modes, even if origin mode is set later.
    const alt_active = term.screens.active_key == .alternate;
    if (alt_active) {
        if (term.screens.get(.primary)) |primary| {
            try emitScreenContent(w, primary);
            try emitScreenExtras(w, primary);
            try emitCursorRestore(w, term, primary, false);
            try emitSemanticPromptState(w, primary);
        }
    }

    // Terminal modes that differ from their defaults. Safe to emit
    // before content because content is emitted row-by-row and never
    // relies on autowrap.
    //
    // DECCOLM's gate must come first: the mode table declares mode 3
    // (132_column) before mode 40 (enable_mode_3), but a target that
    // sees ?3h before ?40h silently drops the column-mode switch.
    const allow_deccolm = term.modes.get(.enable_mode_3);
    if (allow_deccolm != @field(term.modes.default, "enable_mode_3")) {
        const suffix: []const u8 = if (allow_deccolm) "h" else "l";
        try w.print("\x1b[?40{s}", .{suffix});
    }
    // The mode bits record every mouse-tracking mode ever set, but the
    // active one on a real terminal is last-write-wins across a single
    // mutually exclusive field. Hold the winner back from the
    // table-ordered loop and emit it after, so it wins on the target
    // too regardless of mode-table order.
    const mouse_winner: ?vt.Mode = switch (term.flags.mouse_event) {
        .none => null,
        .x10 => .mouse_event_x10,
        .normal => .mouse_event_normal,
        .button => .mouse_event_button,
        .any => .mouse_event_any,
    };
    // Zig 0.17 split std.builtin.Type.Enum.fields into parallel
    // field_names / field_values arrays.
    const mode_info = @typeInfo(vt.Mode).@"enum";
    inline for (mode_info.field_names, mode_info.field_values) |field_name, field_value| {
        if (comptime !std.mem.eql(u8, field_name, "enable_mode_3")) {
            const mode: vt.Mode = @enumFromInt(field_value);
            const current = term.modes.get(mode);
            const default_val = @field(term.modes.default, field_name);
            if (current != default_val and mode != mouse_winner) {
                const tag: vt.modes.ModeTag = @bitCast(@intFromEnum(mode));
                const prefix = if (tag.ansi) "" else "?";
                const suffix = if (current) "h" else "l";
                try w.print("\x1b[{s}{d}{s}", .{ prefix, tag.value, suffix });
            }
        }
    }
    if (mouse_winner) |winner| {
        const tag: vt.modes.ModeTag = @bitCast(@intFromEnum(winner));
        try w.print("\x1b[?{d}h", .{tag.value});
    }

    // Entering the alt screen copied the primary screen's pen and
    // charset state into it; neutralize both so the content below lands
    // verbatim. The alt extras at the end re-apply the real end state.
    if (alt_active) {
        // SGR reset, then GL := G0 (SI) and GR := G2 (LS2R).
        try w.writeAll("\x1b[0m\x0f\x1b}");

        // If the inherited G0 charset remaps ASCII, re-designate it to
        // ASCII for the content feed. The alt extras can always restore
        // the final G0: no sequence designates utf8, but an alt G0 of
        // utf8 implies the inherited (primary) G0 was already utf8, so
        // this branch won't have fired in that case.
        if (term.screens.get(.primary)) |primary| {
            switch (primary.charset.charsets.get(.G0)) {
                .utf8, .ascii => {},
                .british, .dec_special => try w.writeAll("\x1b(B"),
            }
        }
    }

    // An alt-screen switch copies the previous screen's cursor, so home
    // it before laying down the active screen's rows.
    try w.writeAll("\x1b[H");
    try emitScreenContent(w, term.screens.active);

    // The shell's OSC 2 title, ahead of OSC 7: a client with no title
    // yet takes the OSC 7 path as its title. ghostty's formatter has no
    // title extra. An empty title reads as null. Control bytes cannot
    // be framed in an OSC string, so such a title is skipped.
    if (term.getTitle()) |title| {
        if (oscFramable(title)) try w.print("\x1b]2;{s}\x1b\\", .{title});
    }

    // Margins, tabstops, and modifyOtherKeys come from ghostty's
    // own TerminalFormatter so their emission tracks upstream. They
    // must stay after content (margins would confine the row feed to
    // the scroll region) and before the final CUP (DECSTBM homes the
    // cursor and tabstop emission moves it), which is why the
    // ready-made `Extra.all` preset isn't usable.
    var tail: vt.formatter.TerminalFormatter = .init(term, .{ .emit = .vt });
    tail.content = .none;
    tail.extra = .none;
    tail.extra.scrolling_region = true;
    tail.extra.tabstops = true;
    tail.extra.keyboard = true;
    try tail.format(w);

    // OSC 7 is written here, not by the formatter's `pwd` extra: that
    // writes `terminal.pwd.items`, which ends in a NUL sentinel.
    if (term.getPwd()) |pwd| {
        if (oscFramable(pwd)) try w.print("\x1b]7;{s}\x1b\\", .{pwd});
    }

    // Active screen extras, then the cursor restore last.
    try emitScreenExtras(w, term.screens.active);
    try emitCursorRestore(w, term, term.screens.active, true);
    try emitSemanticPromptState(w, term.screens.active);

    return builder.toOwnedSlice();
}

/// Reproduces the cursor's OSC 133 semantic state (cursor row mark plus
/// the cursor's prompt/input/output content kind) so a client that
/// parses the replay on a blank terminal sees `cursorIsAtPrompt()` for
/// an idle shell. Only 133;P, 133;B and 133;I are emitted: they move no
/// cursor and are ignored by the client's termio handler, whereas
/// 133;C/D would send start/stop_command to the app and A/N/L can move
/// the cursor. The two states P/B/I cannot express (output content on a
/// marked row; prompt content on an unmarked row) are deliberately left
/// at the blank-slate default (client: not at a prompt, so Calyx asks
/// before closing).
fn emitSemanticPromptState(w: *std.Io.Writer, screen: *const vt.Screen) !void {
    const cursor = &screen.cursor;
    if (cursor.semantic_content == .output) return;
    switch (cursor.page_row.semantic_prompt) {
        .prompt => try w.writeAll("\x1b]133;P;k=i\x1b\\"),
        .prompt_continuation => try w.writeAll("\x1b]133;P;k=c\x1b\\"),
        .none => {},
    }
    if (cursor.semantic_content == .input) {
        if (cursor.semantic_content_clear_eol) {
            try w.writeAll("\x1b]133;I\x1b\\");
        } else {
            try w.writeAll("\x1b]133;B\x1b\\");
        }
    }
}

/// Emits one screen's cell contents (scrollback + visible area) as VT
/// bytes: rows top to bottom, each terminated by CR LF, with SGR
/// transitions where cell styles change. Since ghostty 1.4 the formatter
/// itself emits the trailing blank rows for `.vt` output with
/// `trim = false`, so the shim no longer pads them (doing so doubled the
/// blank tail and grew the replayed terminal's scrollback).
fn emitScreenContent(w: *std.Io.Writer, screen: *const vt.Screen) !void {
    var content: vt.formatter.PageListFormatter = .init(&screen.pages, .{
        .emit = .vt,
        // Re-emit each visual row as-is instead of relying on the
        // target's autowrap: correct even when DECAWM is off, at the
        // cost of losing soft-wrap flags on the target (invisible to
        // plain dumps; noted for P2).
        .unwrap = false,
        // Trailing space cells are real cells; dropping them would
        // desync dumps that preserve them (dump_text uses trim=false).
        .trim = false,
    });
    try content.format(w);
}

/// Emits one screen's non-content state: SGR style, hyperlink,
/// protection, kitty keyboard flags, and charsets. The cursor is
/// excluded; use `emitCursorRestore` so it can land after any
/// cursor-moving emissions.
fn emitScreenExtras(w: *std.Io.Writer, screen: *const vt.Screen) !void {
    var extras: vt.formatter.ScreenFormatter = .init(screen, .{ .emit = .vt });
    extras.content = .none;
    extras.extra = .all;
    extras.extra.cursor = false;
    try extras.format(w);
}

/// Restores the cursor via CUP. With origin mode in effect, a target
/// terminal interprets CUP relative to the scrolling region (and `?6h`
/// itself homes the cursor, so toggling origin off/on around an
/// absolute CUP cannot work); emit region-relative coordinates then.
/// `origin_applies` is false while replaying the primary screen under
/// an engaged alt screen: at that point in the byte stream the target
/// hasn't received the mode replay yet, so CUP is always absolute.
fn emitCursorRestore(
    w: *std.Io.Writer,
    term: *const vt.Terminal,
    screen: *const vt.Screen,
    origin_applies: bool,
) !void {
    const cursor = &screen.cursor;
    var row: usize = @as(usize, cursor.y) + 1;
    var col: usize = @as(usize, cursor.x) + 1;
    if (origin_applies and term.modes.get(.origin)) {
        row = @as(usize, cursor.y -| term.scrolling_region.top) + 1;
        col = @as(usize, cursor.x -| term.scrolling_region.left) + 1;
    }
    try w.print("\x1b[{d};{d}H", .{ row, col });
}

pub export fn gvt_buffer_free(ptr: ?[*]u8, len: usize) callconv(.c) void {
    const p = ptr orelse return;
    alloc.free(p[0..len]);
}

/// Plain-text dump of scrollback + visible screen of the active screen,
/// used by tests to assert state equivalence. Buffer ownership passes to
/// the caller, who must release it via `gvt_buffer_free`.
pub export fn gvt_dump_text(
    t: ?*anyopaque,
    out_ptr: ?*?[*]u8,
    out_len: ?*usize,
) callconv(.c) i32 {
    const out = OutBuf.init(out_ptr, out_len) orelse return err_invalid;
    const self = fromHandle(t) orelse return err_invalid;
    const text = self.terminal.screens.active.dumpStringAlloc(
        alloc,
        .{ .screen = .{} },
    ) catch return err_nomem;
    out.set(@constCast(text));
    return 0;
}

pub export fn gvt_cursor_pos(
    t: ?*anyopaque,
    out_row: ?*u16,
    out_col: ?*u16,
) callconv(.c) i32 {
    if (out_row) |r| r.* = 0;
    if (out_col) |c| c.* = 0;
    const self = fromHandle(t) orelse return err_invalid;
    const cursor = &self.terminal.screens.active.cursor;
    if (out_row) |r| r.* = cursor.y;
    if (out_col) |c| c.* = cursor.x;
    return 0;
}

/// Total rows tracked (scrollback + visible) for the active screen.
/// Oracle for scrollback-depth regressions that `gvt_dump_text` alone
/// can miss (trailing blank rows, byte-budget eviction).
pub export fn gvt_total_rows(
    t: ?*anyopaque,
    out_total: ?*u32,
) callconv(.c) i32 {
    const ot = out_total orelse return err_invalid;
    ot.* = 0;
    const self = fromHandle(t) orelse return err_invalid;
    const total = self.terminal.screens.active.pages.total_rows;
    ot.* = std.math.cast(u32, total) orelse return err_invalid;
    return 0;
}

/// Responder callback contract for detached-mode queries (P2). Wired
/// here for ABI stability; not exercised by any P1 test. `bytes` is
/// non-nullable, matching the Rust-side declaration.
pub const gvt_responder_fn = *const fn (
    ctx: ?*anyopaque,
    bytes: [*]const u8,
    len: usize,
) callconv(.c) void;

pub export fn gvt_terminal_set_responder(
    t: ?*anyopaque,
    ctx: ?*anyopaque,
    responder: ?gvt_responder_fn,
) callconv(.c) void {
    const self = fromHandle(t) orelse return;
    self.responder_ctx = ctx;
    self.responder = responder;
}

test "feed and dump round-trip" {
    const handle = gvt_terminal_new(80, 24, 65536);
    try std.testing.expect(handle != null);
    defer gvt_terminal_free(handle);

    try std.testing.expectEqual(@as(i32, 0), gvt_terminal_feed(handle, "hi", 2));

    var ptr: ?[*]u8 = null;
    var len: usize = 0;
    try std.testing.expectEqual(@as(i32, 0), gvt_dump_text(handle, &ptr, &len));
    defer gvt_buffer_free(ptr, len);
    try std.testing.expectEqualStrings("hi", ptr.?[0..len]);
}

test "kitty graphics images are not stored" {
    const handle = gvt_terminal_new(80, 24, 65536);
    try std.testing.expect(handle != null);
    defer gvt_terminal_free(handle);

    // Transmit-and-display a 1x1 RGB image with the payload sent
    // directly (t=d); the replay never carries images, so none may be
    // kept.
    const apc = "\x1b_Ga=T,f=24,s=1,v=1,t=d,i=1;AAAA\x1b\\";
    try std.testing.expectEqual(@as(i32, 0), gvt_terminal_feed(handle, apc, apc.len));

    const self = fromHandle(handle).?;
    const storage = &self.terminal.screens.active.kitty_images;
    try std.testing.expectEqual(@as(usize, 0), storage.images.count());
    try std.testing.expectEqual(@as(usize, 0), storage.total_bytes);
    try std.testing.expect(!storage.enabled());

    // A screen created later (alternate) inherits the same limit.
    try std.testing.expectEqual(@as(i32, 0), gvt_terminal_feed(handle, "\x1b[?1049h", 8));
    try std.testing.expectEqual(@as(i32, 0), gvt_terminal_feed(handle, apc, apc.len));
    try std.testing.expectEqual(
        @as(usize, 0),
        self.terminal.screens.active.kitty_images.images.count(),
    );
    try std.testing.expect(!self.terminal.screens.active.kitty_images.enabled());
}

test "replay of a never-fed terminal is empty" {
    const a = gvt_terminal_new(80, 24, 65536);
    try std.testing.expect(a != null);
    defer gvt_terminal_free(a);

    var ptr: ?[*]u8 = null;
    var len: usize = 0;
    try std.testing.expectEqual(@as(i32, 0), gvt_render_replay(a, &ptr, &len));
    defer gvt_buffer_free(ptr, len);
    try std.testing.expectEqual(@as(usize, 0), len);
    try std.testing.expect(ptr == null);
}

test "replay after a zero-length feed is still empty" {
    const a = gvt_terminal_new(80, 24, 65536);
    try std.testing.expect(a != null);
    defer gvt_terminal_free(a);

    try std.testing.expectEqual(@as(i32, 0), gvt_terminal_feed(a, "", 0));

    var ptr: ?[*]u8 = null;
    var len: usize = 0;
    try std.testing.expectEqual(@as(i32, 0), gvt_render_replay(a, &ptr, &len));
    defer gvt_buffer_free(ptr, len);
    try std.testing.expectEqual(@as(usize, 0), len);
    try std.testing.expect(ptr == null);
}

test "replay after one fed byte starts with the blank-slate sequence" {
    const a = gvt_terminal_new(80, 24, 65536);
    try std.testing.expect(a != null);
    defer gvt_terminal_free(a);

    try std.testing.expectEqual(@as(i32, 0), gvt_terminal_feed(a, "x", 1));

    var ptr: ?[*]u8 = null;
    var len: usize = 0;
    try std.testing.expectEqual(@as(i32, 0), gvt_render_replay(a, &ptr, &len));
    defer gvt_buffer_free(ptr, len);
    const blank_slate = "\x1bc\x1b[3J";
    try std.testing.expect(len >= blank_slate.len);
    try std.testing.expectEqualStrings(blank_slate, ptr.?[0..blank_slate.len]);
}

test "total rows of a fresh terminal equals its height" {
    const handle = gvt_terminal_new(80, 24, 65536);
    try std.testing.expect(handle != null);
    defer gvt_terminal_free(handle);

    var total: u32 = 0;
    try std.testing.expectEqual(@as(i32, 0), gvt_total_rows(handle, &total));
    try std.testing.expectEqual(@as(u32, 24), total);
}

const SemanticState = struct {
    row: vt.page.Row.SemanticPrompt,
    content: vt.page.Cell.SemanticContent,
    clear_eol: bool,
};

fn semanticStateOf(handle: ?*anyopaque) SemanticState {
    const cursor = &fromHandle(handle).?.terminal.screens.active.cursor;
    return .{
        .row = cursor.page_row.semantic_prompt,
        .content = cursor.semantic_content,
        .clear_eol = cursor.semantic_content_clear_eol,
    };
}

fn atPrompt(handle: ?*anyopaque) bool {
    return fromHandle(handle).?.terminal.cursorIsAtPrompt();
}

fn feedAll(handle: ?*anyopaque, bytes: []const u8) !void {
    try std.testing.expectEqual(@as(i32, 0), gvt_terminal_feed(handle, bytes.ptr, bytes.len));
}

fn replayOwned(handle: ?*anyopaque) ![]u8 {
    var ptr: ?[*]u8 = null;
    var len: usize = 0;
    try std.testing.expectEqual(@as(i32, 0), gvt_render_replay(handle, &ptr, &len));
    defer gvt_buffer_free(ptr, len);
    return std.testing.allocator.dupe(u8, ptr.?[0..len]);
}

const ReplayPair = struct {
    daemon: ?*anyopaque,
    client: ?*anyopaque,
    replay: []u8,

    fn deinit(self: ReplayPair) void {
        std.testing.allocator.free(self.replay);
        gvt_terminal_free(self.client);
        gvt_terminal_free(self.daemon);
    }
};

fn replayIntoFreshClient(daemon: ?*anyopaque) !ReplayPair {
    const replay = try replayOwned(daemon);
    errdefer std.testing.allocator.free(replay);
    const client = gvt_terminal_new(80, 24, 65536);
    try std.testing.expect(client != null);
    errdefer gvt_terminal_free(client);
    try feedAll(client, replay);
    return .{ .daemon = daemon, .client = client, .replay = replay };
}

fn daemonFedWith(bytes: []const u8) !?*anyopaque {
    const daemon = gvt_terminal_new(80, 24, 65536);
    try std.testing.expect(daemon != null);
    errdefer gvt_terminal_free(daemon);
    try feedAll(daemon, bytes);
    return daemon;
}

fn expectNoForbiddenSemanticMarks(replay: []const u8) !void {
    const forbidden = [_][]const u8{
        "\x1b]133;A",
        "\x1b]133;N",
        "\x1b]133;L",
        "\x1b]133;C",
        "\x1b]133;D",
    };
    for (forbidden) |needle| {
        try std.testing.expect(std.mem.indexOf(u8, replay, needle) == null);
    }
}

fn expectReplayIdempotent(pair: ReplayPair) !void {
    const again = try replayOwned(pair.client);
    defer std.testing.allocator.free(again);
    try std.testing.expectEqualStrings(pair.replay, again);
}

fn expectSemanticStateCarried(
    bytes: []const u8,
    expected: SemanticState,
    expected_at_prompt: bool,
) !void {
    const pair = try replayIntoFreshClient(try daemonFedWith(bytes));
    defer pair.deinit();
    try std.testing.expectEqual(expected, semanticStateOf(pair.daemon));
    try std.testing.expectEqual(expected_at_prompt, atPrompt(pair.daemon));
    try std.testing.expectEqual(expected, semanticStateOf(pair.client));
    try std.testing.expectEqual(expected_at_prompt, atPrompt(pair.client));
    try expectNoForbiddenSemanticMarks(pair.replay);
    try expectReplayIdempotent(pair);
}

const osc133_a = "\x1b]133;A\x1b\\";
const osc133_b = "\x1b]133;B\x1b\\";
const osc133_i = "\x1b]133;I\x1b\\";
const osc133_c = "\x1b]133;C\x1b\\";
const osc133_p_continuation = "\x1b]133;P;k=c\x1b\\";

test "replay keeps an idle zsh-like prompt at the prompt" {
    try expectSemanticStateCarried(
        osc133_a ++ "$ " ++ osc133_b,
        .{ .row = .prompt, .content = .input, .clear_eol = false },
        true,
    );
}

test "replay carries prompt row with input content cleared to eol" {
    try expectSemanticStateCarried(
        osc133_a ++ "$ " ++ osc133_i,
        .{ .row = .prompt, .content = .input, .clear_eol = true },
        true,
    );
}

test "replay carries prompt continuation row with input content" {
    try expectSemanticStateCarried(
        osc133_p_continuation ++ "> " ++ osc133_b,
        .{ .row = .prompt_continuation, .content = .input, .clear_eol = false },
        true,
    );
}

test "replay carries unmarked row with input content" {
    try expectSemanticStateCarried(
        osc133_b,
        .{ .row = .none, .content = .input, .clear_eol = false },
        true,
    );
}

test "replay carries prompt row with prompt content" {
    try expectSemanticStateCarried(
        osc133_a ++ "$ ",
        .{ .row = .prompt, .content = .prompt, .clear_eol = false },
        true,
    );
}

test "replay carries prompt continuation row with prompt content" {
    try expectSemanticStateCarried(
        osc133_p_continuation ++ "> ",
        .{ .row = .prompt_continuation, .content = .prompt, .clear_eol = false },
        true,
    );
}

test "replay of plain output stays not at prompt" {
    try expectSemanticStateCarried(
        "hello",
        .{ .row = .none, .content = .output, .clear_eol = false },
        false,
    );
}

test "replay of a running command emits no semantic marks" {
    const pair = try replayIntoFreshClient(try daemonFedWith(
        osc133_a ++ "$ " ++ osc133_b ++ "sleep 30\r\n" ++ osc133_c,
    ));
    defer pair.deinit();
    try std.testing.expect(!atPrompt(pair.daemon));
    try std.testing.expect(!atPrompt(pair.client));
    try std.testing.expect(std.mem.indexOf(u8, pair.replay, "\x1b]133;") == null);
    try expectReplayIdempotent(pair);
}

test "replay of output on a prompt row lands not at prompt" {
    const pair = try replayIntoFreshClient(try daemonFedWith(
        osc133_a ++ "$ " ++ osc133_b ++ "x" ++ osc133_c,
    ));
    defer pair.deinit();
    const daemon_state = semanticStateOf(pair.daemon);
    try std.testing.expectEqual(vt.page.Row.SemanticPrompt.prompt, daemon_state.row);
    try std.testing.expectEqual(vt.page.Cell.SemanticContent.output, daemon_state.content);
    try std.testing.expect(fromHandle(pair.daemon).?.terminal.screens.active.cursor.x != 0);
    try std.testing.expect(atPrompt(pair.daemon));
    try std.testing.expect(!atPrompt(pair.client));
    try expectNoForbiddenSemanticMarks(pair.replay);
    try expectReplayIdempotent(pair);
}

test "replay of prompt content on an unmarked row lands not at prompt" {
    const daemon = try daemonFedWith("$ ");
    const cursor = &fromHandle(daemon).?.terminal.screens.active.cursor;
    cursor.page_row.semantic_prompt = .none;
    cursor.semantic_content = .prompt;
    try std.testing.expect(atPrompt(daemon));
    const pair = try replayIntoFreshClient(daemon);
    defer pair.deinit();
    try std.testing.expect(!atPrompt(pair.client));
    try expectNoForbiddenSemanticMarks(pair.replay);
    try expectReplayIdempotent(pair);
}

test "replay carries the primary prompt state underneath the alt screen" {
    const pair = try replayIntoFreshClient(try daemonFedWith(
        osc133_a ++ "$ " ++ osc133_b ++ "\x1b[?1049h" ++ "vim",
    ));
    defer pair.deinit();
    try std.testing.expect(fromHandle(pair.client).?.terminal.screens.active_key == .alternate);
    try std.testing.expect(!atPrompt(pair.daemon));
    try std.testing.expect(!atPrompt(pair.client));
    try expectNoForbiddenSemanticMarks(pair.replay);
    try expectReplayIdempotent(pair);

    try feedAll(pair.daemon, "\x1b[?1049l");
    try feedAll(pair.client, "\x1b[?1049l");
    try std.testing.expect(atPrompt(pair.daemon));
    try std.testing.expectEqual(atPrompt(pair.daemon), atPrompt(pair.client));
    try std.testing.expectEqual(semanticStateOf(pair.daemon), semanticStateOf(pair.client));
}

/// Helper for `scale16` doc: OSC color replies use 16-bit-per-channel
/// `rgb:` syntax; widen an 8-bit channel by bit replication.
fn scale16(channel: u8) u16 {
    return @as(u16, channel) * 0x101;
}

/// Every state a program can leave behind that the replay would hand to
/// a brand-new process: mouse, focus, color-scheme and paste reporting,
/// hidden cursor, application keys, kitty keyboard flags, modifyOtherKeys,
/// scroll margins, tab stops, palette and dynamic colors, title, pwd, an
/// open hyperlink, a colored pen, an OSC 133 prompt, a saved cursor.
const leftover_state = "\x1b[?1003h\x1b[?1006h\x1b[?1004h\x1b[?2031h\x1b[?2004h" ++
    "\x1b[?25l\x1b[?1h\x1b[>1u\x1b[>4;2m\x1b[?7l\x1b[?2027h" ++
    "\x1b]4;1;rgb:12/34/56\x1b\\\x1b]10;rgb:01/02/03\x1b\\\x1b]11;rgb:04/05/06\x1b\\" ++
    "\x1b]2;old title\x1b\\\x1b]7;file://host/old\x1b\\" ++
    "\x1b[1;31m\x1b]8;;https://example.com\x1b\\\x1b[3g\x1b[5G\x1bH\x1b[2;20r" ++
    "\x1b]133;A\x1b\\\x1b]133;B\x1b\\\x1b7\x1b[?1000h";

fn resetOwned(handle: ?*anyopaque) !void {
    try std.testing.expectEqual(@as(i32, 0), gvt_terminal_reset_for_new_process(handle));
}

test "reset for a new process drops leftover modes and keeps content and cursor" {
    const dirty = try daemonFedWith(leftover_state ++ "\x1b[0m\x1b]8;;\x1b\\hello\r\nworld");
    defer gvt_terminal_free(dirty);
    const clean = try daemonFedWith("hello\r\nworld");
    defer gvt_terminal_free(clean);

    try resetOwned(dirty);

    const dirty_replay = try replayOwned(dirty);
    defer std.testing.allocator.free(dirty_replay);
    const clean_replay = try replayOwned(clean);
    defer std.testing.allocator.free(clean_replay);
    try std.testing.expectEqualStrings(clean_replay, dirty_replay);

    const d = fromHandle(dirty).?;
    const c = fromHandle(clean).?;
    try std.testing.expectEqual(c.terminal.screens.active.cursor.x, d.terminal.screens.active.cursor.x);
    try std.testing.expectEqual(c.terminal.screens.active.cursor.y, d.terminal.screens.active.cursor.y);
    try std.testing.expect(d.terminal.flags.mouse_event == .none);
    try std.testing.expect(!d.terminal.flags.modify_other_keys_2);
}

test "reset for a new process restores every mode to its default" {
    // Every mode in the table, flipped away from its default and saved
    // (XTSAVE), so a mode a ghostty update adds is covered without
    // anyone remembering to list it.
    const dirty = try daemonFedWith("content");
    defer gvt_terminal_free(dirty);
    const term = &fromHandle(dirty).?.terminal;
    const mode_info = @typeInfo(vt.Mode).@"enum";
    inline for (mode_info.field_values) |field_value| {
        const mode: vt.Mode = @enumFromInt(field_value);
        term.modes.set(mode, !term.modes.getDefault(mode));
        term.modes.save(mode);
    }

    try resetOwned(dirty);

    inline for (mode_info.field_names, mode_info.field_values) |field_name, field_value| {
        const mode: vt.Mode = @enumFromInt(field_value);
        std.testing.expectEqual(term.modes.getDefault(mode), term.modes.get(mode)) catch |err| {
            std.debug.print("mode {s} not back at its default\n", .{field_name});
            return err;
        };
    }
    try std.testing.expect(std.meta.eql(term.modes.saved, .{}));

    const replay = try replayOwned(dirty);
    defer std.testing.allocator.free(replay);
    const clean = try daemonFedWith("content");
    defer gvt_terminal_free(clean);
    const clean_replay = try replayOwned(clean);
    defer std.testing.allocator.free(clean_replay);
    try std.testing.expectEqualStrings(clean_replay, replay);
}

test "reset for a new process leaves the alternate screen and keeps the primary content" {
    inline for (.{ "\x1b[?47h", "\x1b[?1047h", "\x1b[?1049h" }) |enter| {
        const handle = try daemonFedWith(
            "shell history\r\n" ++ enter ++ "\x1b[2J\x1b[HFULLSCREEN_TUI\x1b[?1003h",
        );
        defer gvt_terminal_free(handle);
        const self = fromHandle(handle).?;
        try std.testing.expect(self.terminal.screens.active_key == .alternate);
        const primary_cursor = self.terminal.screens.get(.primary).?.cursor;

        try resetOwned(handle);

        try std.testing.expect(self.terminal.screens.active_key == .primary);
        try std.testing.expect(self.terminal.screens.get(.alternate) == null);
        try std.testing.expectEqual(primary_cursor.x, self.terminal.screens.active.cursor.x);
        try std.testing.expectEqual(primary_cursor.y, self.terminal.screens.active.cursor.y);

        const replay = try replayOwned(handle);
        defer std.testing.allocator.free(replay);
        try std.testing.expect(std.mem.indexOf(u8, replay, "?47h") == null);
        try std.testing.expect(std.mem.indexOf(u8, replay, "?1047h") == null);
        try std.testing.expect(std.mem.indexOf(u8, replay, "?1049h") == null);
        try std.testing.expect(std.mem.indexOf(u8, replay, "?1003h") == null);
        try std.testing.expect(std.mem.indexOf(u8, replay, "FULLSCREEN_TUI") == null);
        try std.testing.expect(std.mem.indexOf(u8, replay, "shell history") != null);
    }
}

test "reset for a new process drops a half-parsed escape sequence" {
    inline for (.{ "\x1b]2;cut", "\x1b[?1003", "\x1bP1$r", "\x1b_Gi=1" }) |tail| {
        const handle = try daemonFedWith("before\r\n" ++ tail);
        defer gvt_terminal_free(handle);
        try resetOwned(handle);
        try feedAll(handle, "after");

        var ptr: ?[*]u8 = null;
        var len: usize = 0;
        try std.testing.expectEqual(@as(i32, 0), gvt_dump_text(handle, &ptr, &len));
        defer gvt_buffer_free(ptr, len);
        try std.testing.expectEqualStrings("before\nafter", ptr.?[0..len]);
    }
}

test "reset for a new process keeps a never-fed terminal never-fed" {
    const handle = gvt_terminal_new(80, 24, 65536);
    try std.testing.expect(handle != null);
    defer gvt_terminal_free(handle);
    try feedAll(handle, "");
    try resetOwned(handle);

    var ptr: ?[*]u8 = null;
    var len: usize = 0;
    try std.testing.expectEqual(@as(i32, 0), gvt_render_replay(handle, &ptr, &len));
    defer gvt_buffer_free(ptr, len);
    try std.testing.expectEqual(@as(usize, 0), len);
    try std.testing.expect(ptr == null);
}

test "reset for a new process rejects a null handle" {
    try std.testing.expectEqual(err_invalid, gvt_terminal_reset_for_new_process(null));
}
