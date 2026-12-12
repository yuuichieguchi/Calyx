//! Integration tests for `Terminal::reset_for_new_process`.
//!
//! The crash-restore seed feeds a dead process's raw output into a fresh
//! terminal, and a brand-new process owns the PTY afterwards. Whatever
//! the old program switched on and never switched off must not survive
//! into the replay a client of the new process receives, while the
//! primary screen's content and cursor must.

use vt::Terminal;

const SCROLLBACK_BYTES: u32 = 8 * 1024 * 1024;

fn new_terminal() -> Terminal {
    Terminal::new(80, 24, SCROLLBACK_BYTES).expect("create terminal")
}

fn find(haystack: &[u8], needle: &[u8]) -> bool {
    haystack.windows(needle.len()).any(|w| w == needle)
}

/// Mouse (any-motion + SGR), focus events, color-scheme reports, bracketed
/// paste, hidden cursor, application cursor keys, kitty keyboard flags.
const LEFTOVER_MODES: &[u8] = b"\x1b[?1003h\x1b[?1006h\x1b[?1004h\x1b[?2031h\x1b[?2004h\
                                \x1b[?25l\x1b[?1h\x1b[>1u";

/// Palette and dynamic colors, title, pwd, modifyOtherKeys, scroll
/// margins, an extra tab stop, an open hyperlink, a colored pen, an
/// OSC 133 prompt mark and a saved cursor.
const LEFTOVER_STATE: &[u8] = b"\x1b]4;1;rgb:12/34/56\x1b\\\x1b]10;rgb:01/02/03\x1b\\\
                                \x1b]2;old title\x1b\\\x1b]7;file://host/old\x1b\\\
                                \x1b[>4;2m\x1b[2;20r\x1bH\
                                \x1b]8;;https://example.com\x1b\\\x1b[1;31m\
                                \x1b]133;A\x1b\\\x1b]133;B\x1b\\\x1b7";

#[test]
fn reset_removes_leftover_modes_but_keeps_content_and_cursor() {
    let mut dirty = new_terminal();
    dirty.feed(b"prompt$ ls\r\nfile_a file_b").expect("feed text");
    // State the program leaves on after drawing. It is set after the text
    // so no cell carries its pen or hyperlink (those are content, which
    // the reset keeps); DECSTBM homes the cursor, so put it back.
    dirty.feed(LEFTOVER_MODES).expect("feed modes");
    dirty.feed(LEFTOVER_STATE).expect("feed state");
    dirty.feed(b"\x1b[2;14H").expect("restore cursor");
    let cursor = dirty.cursor_pos().expect("cursor before");

    dirty.reset_for_new_process().expect("reset");

    assert_eq!(dirty.cursor_pos().expect("cursor after"), cursor);
    let dump = dirty.dump_text().expect("dump");
    assert!(
        dump.contains("prompt$ ls") && dump.contains("file_a file_b"),
        "{dump:?}"
    );

    // Byte-for-byte the replay of a terminal that only ever saw the text:
    // no mode, keyboard flag, color, title, pwd, margin, tab stop or
    // prompt mark of the dead process is left.
    let mut clean = new_terminal();
    clean
        .feed(b"prompt$ ls\r\nfile_a file_b")
        .expect("feed clean text");
    assert_eq!(
        dirty.render_replay().expect("replay after"),
        clean.render_replay().expect("clean replay")
    );
}

#[test]
fn reset_leaves_the_alternate_screen() {
    let mut t = new_terminal();
    t.feed(b"shell history\r\n\x1b[?1049h\x1b[2J\x1b[HFULLSCREEN_TUI\x1b[?1003h")
        .expect("feed");
    t.reset_for_new_process().expect("reset");

    let replay = t.render_replay().expect("replay");
    for leaked in [&b"\x1b[?1049h"[..], b"\x1b[?1003h", b"FULLSCREEN_TUI"] {
        assert!(
            !find(&replay, leaked),
            "{:?} survived: {replay:?}",
            String::from_utf8_lossy(leaked)
        );
    }
    assert!(find(&replay, b"shell history"), "{replay:?}");
}

#[test]
fn reset_recovers_from_a_truncated_escape_sequence() {
    for tail in [&b"\x1b]2;cut"[..], b"\x1b[?1003", b"\x1bP1$r", b"\x1b_Gi=1"] {
        let mut t = new_terminal();
        t.feed(b"before\r\n").expect("feed");
        t.feed(tail).expect("feed truncated sequence");
        t.reset_for_new_process().expect("reset");
        t.feed(b"after").expect("feed after reset");
        assert_eq!(
            t.dump_text().expect("dump"),
            "before\nafter",
            "tail {:?}",
            String::from_utf8_lossy(tail)
        );
    }
}

#[test]
fn reset_keeps_a_never_fed_terminal_never_fed() {
    let mut t = new_terminal();
    t.feed(b"").expect("zero-length feed");
    t.reset_for_new_process().expect("reset");
    assert!(t.render_replay().expect("replay").is_empty());
}

#[test]
fn reset_drops_title_and_pwd_of_the_dead_process() {
    let mut t = new_terminal();
    t.feed(b"\x1b]2;old title\x1b\\\x1b]7;file://host/old\x1b\\hello")
        .expect("feed");
    t.reset_for_new_process().expect("reset");
    let replay = t.render_replay().expect("replay");
    assert!(!find(&replay, b"old title"), "{replay:?}");
    assert!(!find(&replay, b"file://host/old"), "{replay:?}");
    assert!(find(&replay, b"hello"), "{replay:?}");
}
