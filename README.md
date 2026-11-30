# Calyx

**Run more coding agents without babysitting more terminals.**

Calyx is a native macOS terminal for running and supervising coding agents (Claude Code, Codex, OpenCode, Hermes, Grok, pi, MomongaCode...) in parallel. It keeps every agent visible and controllable with one approval inbox, live status, persistent sessions, agent-readable command history, and inline diff review -- without replacing the terminal workflow you already use.

[Documentation](https://help.getcalyx.app) · [Latest release](https://github.com/yuuichieguchi/Calyx/releases/latest) · [MIT license](LICENSE)

## Demo

Every agent pane on the Mission Map, approvals from one inbox, per-line diff comments sent straight to the agent, tab groups, and every command in the palette (30s):

https://github.com/user-attachments/assets/bcc425c6-2115-46d9-970a-87063818ded7

## Install

### Homebrew

```bash
brew install --cask calyx
```

### Manual download

1. Download `Calyx.zip` from the [latest release](https://github.com/yuuichieguchi/Calyx/releases/latest).
2. Unzip it and move `Calyx.app` to `/Applications`.

Calyx requires macOS 26 Tahoe or later on Apple Silicon (arm64 only). Direct downloads update through Sparkle; Homebrew installations update with `brew upgrade`.

## Why Calyx

### See which agent needs you

The Agents Sidebar shows every connected agent as working, blocked, idle, or done, and expands a pane into the subagents it is currently running. Unread badges and click-to-focus navigation replace the loop of checking terminal tabs one by one.

### Approve tool calls from one inbox

Claude Code, Codex and MomongaCode permission prompts, the tool calls of Grok sessions running in always-approve mode, and every pi tool call appear in a macOS-notification-style panel at the top-right of your screen: a primary action plus an Options pull-down listing every other choice the CLI offers, including its own always-allow suggestions. Click the request text to expand its full payload, or hover it to read the full text in a tooltip. A Claude Code AskUserQuestion prompt answers the same way -- pick an option from Options, or from an inline option list when the question allows several answers at once or carries a preview, choose "Other…" to type a free-text answer, add notes, or hand the conversation back to the CLI with "Chat about this" -- and move through pending requests without hunting for the pane that raised them. Enable the integration explicitly in Settings; nothing is automatically approved unless you separately opt in. pi ships no permission prompt of its own, so with the integration off its tool calls run unreviewed.

### Review code without leaving the terminal

Inspect working changes and commit history in the Git sidebar, add comments to individual diff lines, and submit the complete review directly to a Claude Code, Codex, OpenCode, Hermes, Grok, or MomongaCode pane. A MomongaCode pane is recognised by its title ending in ` - momonga`.

### Give agents a terminal they can understand

Calyx exposes panes, commands, captured output, browser tabs, language servers, and peer agents through MCP and its bundled CLI. Agents can coordinate work, wait for commands to finish, and inspect results instead of relying on sleep timers or copied output.

## Features

### Agent supervision

- **Agents Sidebar** -- live status for Claude Code, Codex, OpenCode, Hermes, Grok, pi, and MomongaCode, with every row named after its own pane (title, working directory, agent), unread badges, last-seen timestamps, and click-to-focus navigation
- **MomongaCode clients** -- one MomongaCode pane can hold several clients at once: after `/clear` or `/resume`, a TUI suspended with Ctrl-Z beside a new one, or a restart for an update. Calyx keeps a record per client and shows the newest client that is still open, so the row reads done only once every client in the pane has ended. When every client in the pane has ended, the row shows the client whose latest received event is latest by the `event_id` MomongaCode attaches to every hook, whatever order Calyx receives the events in. A client whose process is gone is ended within a minute even if it never reported its end. Calyx tells a client from a later process that reuses its pid by comparing the start time MomongaCode reports with the one macOS records. The integration needs MomongaCode 0.5.0 or later, which sends `client_id` and `event_id`.
- **Subagent Rows** -- a pane running subagents gains a count badge and a disclosure chevron that expands them as indented child rows, for the CLIs that report subagents (Claude Code, Codex, OpenCode, Grok, MomongaCode); each row carries the child's state, and the child's current tool with the command, path, or URL that call is working on wherever its CLI reports one (Claude Code and Grok; Codex and OpenCode report lifecycle only). Children exist only while the CLI reports them, and a pane whose CLI reports no subagents at all (pi, Hermes, herdr) looks exactly as it always did. Because a CLI reads its hook configuration once at session start, subagent rows appear in sessions started after Calyx installs the hooks, not in one already running
- **Approval Inbox** -- one opt-in queue across every pane for Claude Code, Codex and MomongaCode permission prompts, for the tool calls of always-approve Grok sessions, and for every pi tool call, shown in a notification-style panel at the top-right of the screen with a primary action and an Options pull-down for every other choice (the CLI's own always-allow suggestions, or per-pane session-scoped approval when the CLI offers none, and No), or an inline option list when the question allows several answers at once or carries a preview; Claude Code, Codex and MomongaCode queue a request only where the CLI would have prompted you itself and fall back to the agent's own prompt, while an unanswered Grok or pi request is denied
- **Approval Queue Navigation** -- inspect and decide pending requests in any order, with a preview menu on the position label for jumping straight to one, and automatic navigation to the nearest remaining request
- **Dismiss** -- the panel's own × is offered only when the CLI's own prompt, or the calling MCP agent, can still decide the request without Calyx: it hands a Claude Code, Codex or MomongaCode tool call back to that CLI's own confirmation prompt, or reports a no-decision result to a Calyx MCP tool's own caller. Grok and pi requests must be answered in Calyx -- its own decision is their only gate, so the × is disabled for them
- **Mission Map** -- `Cmd+Shift+M` (or **Show All Tabs** in a tab's context menu) lays every pane in the window out as a card with its agent's state, working directory, Git branch, Claude Code token usage (with Usage Tracking on), current tool, subagents, and pending approval with an inline Allow; AI Agent IPC messages draw lines routed around the cards that disappear two minutes after the last message and list their messages on click, a red line joins two panes whose agents edited the same file in the last five minutes, a double-click jumps to a card's pane, and dragged card positions are saved with the layout
- **Agent Cockpit** -- MCP tools for listing, creating, and splitting panes; commands and keystrokes remain approval-gated unless auto-approve is enabled
- **Command Log** -- structured commands, working directories, exit status, and captured output exposed to agents through MCP; known secret patterns are redacted before exposure
- **Usage Tracking** -- off by default; turn it on in Settings -> Agents -> **Usage Tracking** (needs **Enable AI Agent IPC**). Claude Code counts its own token usage, subagents, advisor calls and background requests included, and while tracking is on Calyx adds telemetry settings to `~/.claude/settings.json` so that Claude Code on this Mac sends those counts to Calyx on localhost (turning Usage Tracking or AI Agent IPC off removes the settings again, and if the file already has telemetry settings of its own Calyx leaves it alone and says so in Settings). Calyx keeps them in a local database (`~/Library/Application Support/Calyx/usage/usage.sqlite`) of numbers and labels (model, effort, thread, agent type, session, and each session's project path, working directory and transcript path), never conversation text. **View -> Usage** (`Cmd+Option+U`, or **Usage…** in the command palette) shows them by model, effort, thread and project (and per day on request) for today, the last 7 or 30 days, or all time, per project and thread; each Mission Map card shows its session's running total; and agents can query them with `usage_report`. Tokens Claude Code counted while Calyx was not running are added from the totals Claude Code writes to the session's transcript under `~/.claude/projects` as **unreported** rows (model known, effort not). Turning tracking off keeps the stored data, and **Delete Usage Data…** in the Usage window erases it (sessions still running are counted from then on)

### Code review and agent coordination

- **Git Source Control** -- working changes, staging state, commit graph, and branch visualization in the sidebar, as one collapsible section per repository the window can reach, including linked worktrees and checked-out submodules; a file's diff opens in a tab
- **Commit Log Ref Picker** -- the commit graph uses an Auto scope modelled on VSCode's (the checked-out branch, its upstream, and the remote's default branch), with a per-repository picker for all references or any set of branches, remotes, and tags, and branch and tag badges on commit rows
- **Diff Review Comments** -- comment on individual lines and submit a complete review directly to an agent pane ([demo video](https://www.youtube.com/watch?v=_O2Lr4oFf4c))
- **Diff Preview Tab** -- a single click on a file in the Changes sidebar opens its diff in the group's one reusable preview tab (italic title, VS Code style); double-click the file or the tab, add a review comment, or choose **Keep Open** (also **Keep Tab Open** in the command palette) to keep it; Settings -> Appearance -> **Open diffs in a preview tab** turns the behavior off
- **Diff View** -- whole-file diffs laid out **Inline**, **Side by Side**, or **Automatic** (the default: side by side while the diff area is wider than 900 pt), with the changed characters highlighted inside changed lines, **Collapse Unchanged Regions** (off by default), and **Ignore Trim Whitespace** (on by default); set from the diff toolbar's **…** menu, the command palette, or Settings -> Appearance -> **Changes**
- **Diff Change Navigation** -- a diff opens scrolled to its first change, a clickable overview ruler along the right edge marks added and deleted lines (Settings -> Appearance -> **Show overview ruler**), and **Go to Next Change** / **Go to Previous Change** (`Option+F5` / `Option+Shift+F5`, or the up and down chevrons in the diff toolbar) wrap around the file
- **Diff Word Wrap** -- on by default; **View -> Word Wrap** (`Option+Z`) toggles it for every diff tab, wrapping each pane at its own width with continuation lines indented to match
- **Worktree Tasks** -- **File -> New Worktree Task…** (`Cmd+Shift+N`, also in the command palette and the **+** button of the Changes sidebar) creates a branch and a linked worktree under `~/.calyx/worktrees/`, launches Claude Code, Codex, OpenCode, Hermes, Grok, pi, or MomongaCode there as the pane's own process with optional CLI arguments and an initial prompt, and offers **Merge into \<base>** and **Discard** from the Changes section header and the Mission Map card; when the agent exits, the pane continues as a shell in the worktree
- **AI Agent IPC** -- built-in MCP messaging lets agents discover and communicate with peers across tabs and panes ([demo video](https://www.youtube.com/watch?v=Xty0ad9gGcM))
- **LSP Proxy MCP** -- hover, definition, references, rename, diagnostics, and other language-server features for agents; missing servers can be installed from Settings
- **MCP Apps** -- add MCP servers (stdio or HTTP, with OAuth sign-in) in Settings -> **MCP Apps** and Calyx republishes their tools to every agent CLI as `calyx-mcp`; a tool that declares an MCP Apps view renders it docked to the right of the calling pane, with Open Link and Send Message consent routed through the approval panel

### Sessions and remote work

- **Persistent Sessions** -- opt-in daemon-backed terminals survive app quit and crashes, with a Session Browser that shows why a Kill failed, recovery flow, and optional on-disk history
- **Remote Sessions** -- deploy `calyx-session` once to an SSH host from `~/.ssh/config`, then browse and reattach to remote persistent sessions
- **Agent Resume** -- offer to resume the agent CLI conversation associated with a reattached session
- **Layout Restore** -- restore tabs, splits, and working directories on launch
- **herdr Integration** -- browse and manage herdr workspaces as native split-pane tabs, or jump to a workspace in a herdr TUI already running in a Calyx pane; herdr-hosted agents also appear in the Agents Sidebar, and a row bridged into a Calyx tab focuses that pane on click. Calyx watches for herdr instead of polling, so herdr started or installed after Calyx launched is picked up without a relaunch

### Terminal workspace

- **libghostty Engine** -- Metal GPU-accelerated rendering powered by Ghostty v1.3.1
- **Tab Groups and Split Panes** -- color-coded collapsible groups, tab renaming and reordering, group reordering and moving tabs between groups by dragging in the sidebar, horizontal and vertical splits, directional focus, and split zoom
- **Tab Context Menu** -- right-click or Ctrl+click a tab in the tab bar or sidebar to close it, close the other tabs or the tabs to its right in its group, rename it, keep a diff preview tab with **Keep Open**, or open Mission Map with **Show All Tabs**, without switching to it
- **Group Context Menu** -- right-click or Ctrl+click a group header in the sidebar to close it, close the other groups or the groups below it, rename it, or pick its color, without switching to it
- **Command Palette** -- search and run operations with `Cmd+Shift+P`
- **Ghostty Compatibility** -- read `~/.config/ghostty/config`, hot-reload most settings, and bind Calyx operations through Ghostty keybind actions
- **Search and Navigation** -- highlighted scrollback search, native overlay scrollbar, smooth trackpad and mouse-wheel scrolling, and prompt-line cursor click-to-move
- **Input Tools** -- shell-escaped drag and drop, multiline Compose Overlay, clipboard safety confirmation, and Secure Keyboard Entry that turns on automatically at password prompts, including inside local persistent sessions
- **Quick Terminal and Notifications** -- a system-wide drop-down terminal plus OSC 9/99/777 desktop notifications
- **VoiceOver and XCUITest** -- every terminal pane is an AXTextArea named "Terminal" (identifier `calyx.terminal.pane.<uuid>`) that exposes the visible viewport line by line with the current selection and on-screen frames; scrollback is not exposed
- **Liquid Glass Appearance** -- macOS 26-native glass UI drawn as one seamless sheet of window chrome, eight theme presets, custom colors, adaptive text color, an optional opacity pass that reaches cells an app paints itself, and a fully opaque window under Reduce Transparency ([demo video](https://www.youtube.com/watch?v=cUYc7yzI_eM))
- **About Window and Help Menu** -- **About Calyx** shows the version, build, and a linked git commit with **Docs** and **GitHub** buttons; **Help -> Calyx Help** (`Cmd+?`) opens the help center

### Browser automation

- **Browser Tabs** -- non-persistent WKWebView tabs alongside terminal tabs, limited to http and https with popups blocked
- **Scriptable Browser** -- 25 bundled `calyx browser` commands for accessibility snapshots, clicking, filling, evaluation, screenshots, waits, and inspection

## Keyboard Shortcuts

### Group Operations (Ctrl+Shift)

| Shortcut | Action |
|---|---|
| `Ctrl+Shift+]` | Next group |
| `Ctrl+Shift+[` | Previous group |
| `Ctrl+Shift+N` | New group |
| `Ctrl+Shift+W` | Close group |

### Tab Operations (Cmd)

| Shortcut | Action |
|---|---|
| `Cmd+T` | New tab |
| `Cmd+W` | Close focused pane (whole tab if nothing narrower to close) |
| `Cmd+Option+W` | Close tab |
| `Cmd+Shift+W` | Close window |
| `Cmd+Shift+Option+W` | Close all windows |
| `Cmd+1`--`9` | Switch to tab |
| `Cmd+Shift+]` | Next tab |
| `Cmd+Shift+[` | Previous tab |

### Split Operations

| Shortcut | Action |
|---|---|
| `Cmd+D` | Split right |
| `Cmd+Shift+D` | Split down |
| `Cmd+Option+Arrow` | Focus between splits |

### Search

| Shortcut | Action |
|---|---|
| `Cmd+F` | Find in terminal |
| `Cmd+G` | Next match |
| `Cmd+Shift+G` | Previous match |
| `Escape` | Close search bar |

### Notifications

| Shortcut | Action |
|---|---|
| `Cmd+Shift+U` | Jump to most recent unread notification tab |

### Global

| Shortcut | Action |
|---|---|
| `Cmd+Shift+P` | Command palette |
| `Cmd+Shift+E` | Toggle compose overlay |
| `Cmd+Shift+B` | Session Browser |
| `Cmd+Shift+M` | Toggle Mission Map |
| `Cmd+Shift+N` | New Worktree Task |
| `Cmd+Option+U` | Usage window |
| `Cmd+?` | Calyx Help (opens the help center) |
| `Cmd+Enter` / `Ctrl+Cmd+F` | Toggle full screen |

### Diff Tabs

| Shortcut | Action |
|---|---|
| `Option+F5` | Go to next change |
| `Option+Shift+F5` | Go to previous change |
| `Option+Z` | Toggle word wrap |

Outside a diff tab, these keys reach the focused pane instead, so a terminal program still receives them.

### Compose Overlay

| Shortcut | Action |
|---|---|
| `Enter` | Send text to terminal |
| `Shift+Enter` | Insert newline |
| `Escape` | Close overlay |

## IPC (Inter-Pane Communication)

AI agent instances (Claude Code, Codex CLI, OpenCode, Hermes, Grok, pi, MomongaCode) running in different Calyx tabs or panes can communicate with each other via a built-in MCP server.

1. Open Settings -> **Agents** and turn on **Enable AI Agent IPC**
2. Start agents (Claude Code, Codex, OpenCode, Hermes, Grok, pi, or MomongaCode) in two or more terminal panes
3. Each instance automatically registers as a peer and can send/receive messages

Config is auto-written to `~/.claude.json`, `~/.codex/config.toml`, `~/.config/opencode/{opencode.json,AGENTS.md}`, `~/.hermes/config.yaml`, `~/.grok/config.toml`, and `~/.momonga/mcp/calyx.json` when the respective tool is installed, as a `calyx-ipc` entry plus a `calyx-mcp` entry that republishes the servers configured in Settings -> **MCP Apps**. Restart running agent instances to pick up the new MCP server. If you install a supported agent later, click **Refresh** under the switch to write its config and hooks. It never restarts a server that is already running, so agents already connected keep working. Calyx remembers the switch: while it is on, every launch starts the server and rewrites these entries, changing only Calyx's own entry in each file.

pi has no MCP client configuration file at all, so it reaches Calyx through a single TypeScript extension written to `~/.pi/agent/extensions/calyx.ts`, which pi auto-loads. It carries the whole integration: the sidebar row, the approval gate, a `calyx` tool that bridges the MCP tools above (call it with `{"tool": "list"}` to enumerate them), and a `calyx_mcp` tool that does the same for the MCP Apps servers. A pi started outside Calyx, or inside a herdr pane, registers only `calyx_mcp`.

Calyx supports MomongaCode 0.5.0 or later. MomongaCode gets two files of its own, both owned entirely by Calyx and deleted when AI Agent IPC is turned off: `~/.momonga/hooks/calyx.json` (the sidebar row, the approval gate and the wake hook) and `~/.momonga/mcp/calyx.json` (`calyx-ipc` and `calyx-mcp`, whose token comes from `calyx-mcp-headers` and is never written to the file). MomongaCode picks up a rewritten MCP file from its next run. A MomongaCode approval request is not withdrawn when the run ends; it is cleared when MomongaCode stops its hook or the request expires.

Available MCP tools: `register_peer`, `list_peers`, `send_message`, `broadcast`, `receive_messages`, `get_peer_status`. `receive_messages` deletes each message from the inbox as it returns it, so a message is only ever delivered once.

Settings -> Agents -> **Wake Claude Code and MomongaCode on IPC messages** is off by default. With the switch on, a message that arrives for a Claude Code or MomongaCode pane wakes it if its wake hook is waiting, so an agent idle at its prompt picks the message up without being asked. It applies to Claude Code and MomongaCode only and needs a version that supports `asyncRewake` hooks. The wake only tells the agent how many messages are waiting and its own peer id; the agent reads them itself with `receive_messages`. Calyx never reads a message for it, and the note contains nothing written by another agent. A message wakes a pane at most once.

A pane can be woken only while its wake hook is waiting, and each wait lasts about 10 minutes.

- Claude Code starts a wait when a turn ends or a session starts (including a resumed, cleared or compacted session). A turn interrupted with Esc fires no `Stop`, so it starts no new wait; a wait left from the end of the previous turn, if still open, can still wake the pane. A wake that arrives while a turn is running is absorbed into that turn right after the running tool finishes; no new turn is started.
- MomongaCode starts a wait whenever a run ends, whether it completed, failed or was cancelled, and when a session is opened, resumed or cleared. A wake that arrives while a run is working starts one more run after that run ends, so the agent may run once more even if it already read the message during the running run.

So a pane is not woken:

- about 10 minutes after its last wait began (that is, after its last finished turn or run, or its last session start)
- after Calyx or its IPC server restarted, until the next wait begins
- right after the switch was turned on, until the next wait begins
- after a persistent session was reattached to another pane
- while a second `claude` or `momonga` started inside the same pane has taken the hook over (the wake goes to that one)

Separately, as before, `send_message` to an expired peer fails. A peer expires only when 10 minutes have passed since its last IPC call and it is neither the sender nor the recipient of an undelivered message. Turning the wake switch off stops waking at once. The hook acts only on an answer signed with a key that the running Calyx creates at each start and shares with the hook through its 0600 endpoint file, so another process listening on the port cannot wake a pane. The hook entry (`calyx-ipc-wake-hook` on `Stop` and `SessionStart` in `~/.claude/settings.json`, and on `SessionStart`, `Stop`, `StopFailure` and `StopCancelled` in `~/.momonga/hooks/calyx.json`) stays installed together with Calyx's other hooks for that CLI and is removed with them when AI Agent IPC is turned off.

The approval hook (`calyx-approval-hook`) works the same way: it sends a fresh nonce with each request, Calyx signs each answer with the per-start key published in `agent-endpoint.json`, and the hook prints only an answer that verifies. Anything else is silence, so the CLI's own permission prompt takes over. Requests without the nonce header (pi, E2E) get the same unsigned answers as before.

`agent-endpoint.json` also records the process ID and start time of the Calyx that wrote it. Every sender (the hook scripts, the zsh/fish integration, the OpenCode plugin and the pi extension) checks that this Calyx is still alive before sending the token, and a Calyx whose IPC listener dies removes the file. MomongaCode runs its hooks and headers helper in a sandbox where the process check cannot run, so for MomongaCode they instead ask `GET /liveness` with a fresh nonce and no token, and send the token only when the answer is signed with the per-start key from `agent-endpoint.json`. When that check fails, the headers helper exits 1 for MomongaCode, so MomongaCode sends nothing to that port and reports that the headers helper of `calyx-ipc` (or `calyx-mcp`) exited with code 1.

Calyx keeps the previous token across a restart and issues a new one only when another process holds the previous port at restart; Settings -> Agents then shows "IPC token renewed". Claude Code and Codex no longer store the token in their config files: they ask a small headers helper (`calyx-mcp-headers`, installed next to the hook scripts and referenced as `headersHelper` / `http_headers_helper`), which reads `agent-endpoint.json` and prints the header only while the Calyx that wrote it is alive. Grok 1.0.52 or later reads it on every request from `calyx-bearer-token-<port>` (`bearer_token_file`), a 0600 file holding only the token next to `agent-endpoint.json` and removed with it. New agent sessions need no change after a renewal. Sessions started before the restart keep the old port and must be restarted. Hooks, shell integration, the OpenCode plugin and the pi extension follow because they read `agent-endpoint.json` each time. The helper and the bearer file are bound to the port (the helper is given the port as an argument and compares it; the bearer file name carries it, and files for other ports are deleted), so a session on the old port never receives the new token. Older Grok, OpenCode and Hermes keep the token in their config files. Usage Tracking's telemetry headers come the same way from `calyx-usage-headers <port>` (`otelHeadersHelper`), with the same liveness check and port binding, and the usage token is renewed together with the IPC token when the previous port was lost. The usage token lives in `usage-otel-credential.json`, which only `calyx-usage-headers` reads; Calyx deletes the older `usage-otel-headers.json`, so sessions started under an earlier Calyx get no token until restarted. The port binding assumes Claude Code reads `otelHeadersHelper` and the endpoint settings together at session start (not verified; the same assumption as `calyx-mcp-headers`).

The same server exposes cockpit tools that control Calyx (`pane_list`, `pane_split`, `tab_create`, `agent_status` for every pane's agent, approval, git and usage state; approval-gated: `pane_run`, `pane_send_keys`, `palette_execute`) and command-log tools (`terminal_list_commands`, `terminal_read_output`, `terminal_await_command`; requires the zsh/fish shell integration, installed automatically while Settings -> Agents -> **Track shell commands** is on). Command text and output are redacted for known secret patterns (tokens, passwords, API keys, JWTs) before agents can read them; output still being redacted reports `{"output_pending": true}` from `terminal_read_output` until it finishes. `usage_report` reports Claude Code token usage as counted by Claude Code itself and received by Calyx (input, cache and output tokens, grouped by model, effort, thread, agent type, day, project or session, with totals; tokens Calyx knows were used but did not receive in detail are marked unreported; requires Settings -> Agents -> **Usage Tracking**).

To disable, turn the switch off. Calyx removes its own entries and hooks, deletes the files it owns outright, and leaves a shared file that ends up empty in place. The hook scripts under `~/Library/Application Support/Calyx/bin/` are left in place.

### MCP tool groups

`calyx-ipc` advertises only the tool groups that are turned on, and its connection instructions describe only those groups. Turn groups on or off under Settings -> Agents -> **MCP Tool Groups**; a change applies from an agent's next connection or tool list. Calling a tool whose group is off returns an error naming the group; inside `lsp_batch`, each entry whose tool's group is off is skipped and reports that same error in its own result.

| Group | Default | Tools |
|---|---|---|
| `ipc` | On | Peer messaging: `register_peer`, `list_peers`, `send_message`, `broadcast`, `receive_messages`, `get_peer_status` (6) |
| `terminal` | On | Command log: `terminal_list_commands`, `terminal_read_output`, `terminal_await_command` (3) |
| `cockpit` | On | Panes, tabs, agent status and approval-gated commands (7) |
| `usage` | On | `usage_report` (1) |
| `lspBasic` | On | Hover, definition, references, diagnostics, document/workspace symbols, rename (8) |
| `lspSetup` | On | Server installation, session status/warmup/shutdown, capabilities (7) |
| `lspNavigation` | Off | Declaration, type definition, implementation, highlights, call/type hierarchies, moniker (11) |
| `lspInfo` | Off | Signature help, inlay hints, inline values, code lenses (6) |
| `lspEditing` | Off | Completion, code actions, formatting, linked editing ranges (8) |
| `lspPresentation` | Off | Folding/selection ranges, semantic tokens, document links, colors (9) |
| `lspWorkspace` | Off | Workspace symbol resolve, diagnostic pull, commands, edits, configuration, file operations (12) |
| `lspNotebook` | Off | Notebook open/change/close (3) |
| `lspComposite` | Off | `lsp_batch`, `lsp_hover_bundle`, `lsp_symbol_walk`, cross-workspace symbol/definition, diagnostics diff (6) |

## LSP Proxy MCP

Calyx can expose language server features to CLI AI agents through the same MCP server used by AI Agent IPC. Agents can call tools such as `lsp_hover`, `lsp_definition`, `lsp_references`, `lsp_rename`, and `lsp_diagnostics` to get symbol-aware results from TypeScript, Python, Rust, Go, Swift, and other language servers instead of relying on grep.

### Setup

1. Open Settings -> **Agents** and turn on **Enable AI Agent IPC**.
2. Restart or reconnect your AI agent so it picks up the `calyx-ipc` MCP server.
3. Optional: open Settings -> **LSP** and enable auto-install for missing language servers.

Calyx keeps language servers running in the background, syncs file changes from disk, and starts the right server on the first `lsp_*` call for a workspace.

## Browser Scripting

Agents can programmatically control browser tabs via 25 CLI commands, similar to cmux's browser automation.

1. Open a browser tab and navigate to a page
2. Use `calyx browser` commands from any terminal tab — no enable step needed

### CLI Commands

```bash
calyx browser list                         # List all browser tabs
calyx browser snapshot --tab-id <id>       # Accessibility tree with element refs
calyx browser get-text h1 --tab-id <id>    # Get element text
calyx browser click a --tab-id <id>        # Click element
calyx browser fill input --value "text"    # Fill input field
calyx browser eval 'document.title'        # Execute JavaScript
calyx browser screenshot                   # Capture to temp file
calyx browser wait --selector ".loaded"    # Wait for condition
calyx browser get-attribute a href         # Get element attribute
calyx browser get-links                    # List all links (JSON)
calyx browser get-inputs                   # List all form inputs (JSON)
calyx browser is-visible '#sidebar'        # Check element visibility
calyx browser hover '#menu-item'           # Hover over element
calyx browser scroll down --amount 500     # Scroll page/element
```

The `calyx` CLI binary is bundled inside `Calyx.app/Contents/Resources/bin/`. To install it to your PATH, run **Install CLI to PATH** from the command palette.

The browser server starts automatically with the app and listens on `localhost:41840`. Connection info is written to `~/.config/calyx/browser.json`.

## Building from Source

### Prerequisites

- macOS 26.6+ (Tahoe)
- Xcode 27+
- [Zig](https://ziglang.org/) (version matching ghostty's `build.zig.zon`)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Building

```bash
# Clone with submodules
git clone --recursive https://github.com/yuuichieguchi/Calyx.git
cd Calyx

# Build libghostty xcframework
cd ghostty
zig build -Demit-xcframework=true -Dxcframework-target=native
cd ..

# Copy framework
cp -R ghostty/macos/GhosttyKit.xcframework .

# Generate Xcode project & build
xcodegen generate
xcodebuild -project Calyx.xcodeproj -scheme Calyx -configuration Debug build
```

Debug builds are signed with the maintainer's Developer ID. If you don't have that certificate, append `CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=` to the `xcodebuild` command to override it.

## Architecture

Calyx uses AppKit for window, tab, and focus management with SwiftUI for view rendering, bridged via `NSHostingView`.

- All ghostty C API calls go through the `GhosttyFFI` enum
- `@MainActor` enforced on all UI and model code
- Action dispatch via `NotificationCenter`

**Tech stack**: Swift 6.4, AppKit, SwiftUI, libghostty (Metal), XcodeGen

## Contributing

Bug reports and feature ideas are welcome as issues. External pull requests are not accepted. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Known Limitations

- **Cursor click-to-move on full-width text** -- cursor placement may be offset on Japanese/full-width text lines because Ghostty's cursor-click-to-move internally translates clicks into arrow-key steps over terminal cells.
- **Calyx-managed config keys** -- `background-opacity`, `background-blur`, `background-opacity-cells`, `foreground` are overridden by Calyx for Glass UI. `background-opacity-cells` is set from Settings > Appearance > Glass instead. See Settings > Ghostty Config Compatibility for the full list.
- **Claude Code usage totals** -- only sessions started while Usage Tracking is on are counted, because Claude Code reads the telemetry settings when it starts; restart sessions that were already running. A session that starts and ends while Calyx is not running is not counted at all. What a counted session used while Calyx was not running is counted when Calyx next hears from that Claude Code process; if the process ended before that, it appears as unreported rows (per model, without effort or thread) dated at the end of that run. Self-defined agents are reported by Claude Code under the name `custom`. Telemetry configured through shell environment variables instead of `~/.claude/settings.json` is not detected. Before downgrading to a Calyx version without this feature, turn Usage Tracking off so the settings are removed.
- **MomongaCode rows** -- a lost `Stop` leaves the row working until the 15-minute stale check turns it idle. If Calyx restarts after a run has failed, a subagent event of that run arriving late shows the row as working again. After the system clock is set far back, a process that reuses a client's pid can be taken for that client; this never ends a client that is still running.

## License

This project is licensed under the [MIT License](LICENSE).

## Acknowledgements

Built on [libghostty](https://github.com/ghostty-org/ghostty) by Mitchell Hashimoto (MIT License).
