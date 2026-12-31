# Calyx

**Run more coding agents without babysitting more terminals.**

Calyx is a native macOS terminal for running and supervising coding agents in parallel. It keeps every agent visible and controllable with one approval inbox, live status, persistent sessions, agent-readable command history, and inline diff review -- without replacing the terminal workflow you already use.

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

## Supported agents

Claude Code, Codex, OpenCode, Hermes, Grok, pi, MomongaCode 0.5.0 or later, Google Antigravity, Oh My Pi (omp), CodeBuddy Code, and DeepSeek Harness (dsh). Turn on Settings -> Agents -> **Enable AI Agent IPC**, and Calyx sets up every installed agent for you. What each agent supports is described in [AI agent integration](https://help.getcalyx.app/usage/ai-agents/).

## Features

- **Agents Sidebar** -- every agent pane as working, blocked, idle, or done, with subagent rows, unread badges, and click-to-focus ([details](https://help.getcalyx.app/usage/ai-agents/#agents-sidebar))
- **Approval Inbox** -- permission prompts from every pane in one notification-style panel; nothing is approved automatically unless you opt in ([details](https://help.getcalyx.app/usage/ai-agents/#approving-agent-tool-calls))
- **Mission Map** -- every pane in the window as a card with its agent's state, Git branch, current tool, and pending approval, with lines between the agents that message each other ([details](https://help.getcalyx.app/usage/mission-map/))
- **Git review** -- working changes and commit history in the sidebar, and per-line diff comments submitted as one review to an agent pane ([details](https://help.getcalyx.app/usage/git/), [demo video](https://www.youtube.com/watch?v=_O2Lr4oFf4c))
- **Worktree Tasks** -- start an agent on its own branch in a new worktree, then merge or discard the result ([details](https://help.getcalyx.app/usage/worktree-tasks/))
- **AI Agent IPC** -- agents discover and message each other across tabs and panes through a built-in MCP server, and list, split, and drive panes ([details](https://help.getcalyx.app/usage/ai-agents/#ai-agent-ipc), [demo video](https://www.youtube.com/watch?v=Xty0ad9gGcM))
- **Command Log** -- agents read the commands run in a pane with their exit status and output, and wait for a command to finish ([details](https://help.getcalyx.app/usage/ai-agents/#terminal-command-log))
- **LSP Proxy MCP** -- language servers exposed to agents as `lsp_*` tools ([details](https://help.getcalyx.app/usage/ai-agents/#lsp-proxy-mcp))
- **MCP Apps** -- MCP servers added once in Settings and shared with every agent CLI, with their app views docked beside the calling pane ([details](https://help.getcalyx.app/usage/mcp-apps/))
- **Usage Tracking** -- Claude Code token usage by model, session, project, and day ([details](https://help.getcalyx.app/usage/usage-tracking/))
- **Persistent Sessions** -- terminals that survive quitting Calyx, including sessions on SSH hosts ([details](https://help.getcalyx.app/usage/sessions/))
- **Browser Tabs** -- web pages beside your terminals, scriptable from the bundled `calyx browser` CLI ([details](https://help.getcalyx.app/usage/browser/))
- **Terminal workspace** -- libghostty with Metal rendering, nested tab groups with collapsed unread badges, split panes, a command palette, a Quick Terminal, and a Liquid Glass appearance ([details](https://help.getcalyx.app/usage/tabs-and-splits/))

Keyboard shortcuts and known limitations are on the help site: [Keyboard shortcuts](https://help.getcalyx.app/reference/shortcuts/) · [Known limitations](https://help.getcalyx.app/reference/known-limitations/)

## Building from Source

Calyx is written in Swift 6.4 with AppKit and SwiftUI on top of libghostty, and its Xcode project is generated with XcodeGen.

### Prerequisites

- macOS 26.6+ (Tahoe)
- Xcode 27+
- [Zig](https://ziglang.org/) (version matching ghostty's `build.zig.zon`)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

### Building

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

## Contributing

Bug reports and feature ideas are welcome as issues. External pull requests are not accepted. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

This project is licensed under the [MIT License](LICENSE).

## Acknowledgements

Built on [libghostty](https://github.com/ghostty-org/ghostty) by Mitchell Hashimoto (MIT License).
