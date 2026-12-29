# lmux-pittari agent guide

You're an agent helping someone set up or operate `lmux-pittari` (a fork of [sooftware/lmux](https://github.com/sooftware/lmux)).
Walk the user through setup step by step. Ask before changing any file, show each command before running it, and let the user click the buttons in lmux themselves.

## What lmux-pittari is

- A light, native three-pane macOS terminal workbench for living in **Claude Code**, **Codex**, and **Antigravity (`agy`)** all day. ~35 MB arm64 bundle, built on `libghostty`, ~0.16% foreground / ~0.11% background idle CPU across 10 workspaces (20 panes).
- Three-pane Liquid Glass layout:
  - **Left Sidebar**: workspaces with expandable Tab Trees, status filters, History search (`⇧⌘H`), and a collapsible bottom Notification Bar.
  - **Center Terminal**: GPU-rendered terminal & split preview tabs, floating **Session Command Dock** (1-click command handoff, Inspector Terminal shortcut, Session Docs shortcut), and **Bottom Agent HUD Footer** (status, model, subagents, Context %, Claude 5h/7d & Codex 7d quota reset countdowns, Git stats).
  - **Right Inspector** (`⌥⌘B`): Live Preview (Markdown + offline Mermaid / HTML / plain text), Session Documents, Context Summary (local Apple Intelligence workspace digest), Activity & Telemetry (Trace), companion **Inspector Terminal**, and the native **Ask Panel** (`lmux ask`).
- Never wraps `claude`, `codex`, or `agy`. Uses session-scoped hooks, Status Line Bridge, OSC 7501, and read-only incremental log parsing.
- No network calls from `lmux-pittari` itself (only opt-in `.md`/`.html` previews load remote assets referenced by the opened file in `WKWebView`).

## Requirements

- macOS 14 (Sonoma) or later, Apple Silicon. Check with `sw_vers -productVersion` and `uname -m` (must print `arm64`).
- Not for Linux or Windows.

## Install

Download the latest `lmux-arm64.dmg` (or `.zip`) from [GitHub Releases](https://github.com/jamisliao/lmux-pittari/releases) and drag `lmux.app` into `/Applications`. Inside any lmux terminal tab, `lmux` is automatically on `PATH`.

To build from source, see [App/README.md](../App/README.md). Quitting for an update loses nothing: workspaces, splits, folders, and Claude Code / Codex / Antigravity sessions are restored automatically.

## First launch (the user clicks; you explain)

1. **cmux import** (only if cmux is installed): imports theme, fonts, shortcuts, appearance, notifications, and open workspaces with Claude Code / Codex sessions. Nothing changes in cmux's files; **Undo Import** reverts until quit.
2. **Claude Code hooks (session-scoped)**: `lmux-pittari` writes its own hook settings file on launch and adds a guarded `lmux` shell startup block (`~/.zshrc` / `~/.bashrc` / `~/.bash_profile`) that passes `--settings` only inside `lmux-pittari` terminal tabs, so external terminals and IDEs are untouched. Migrates legacy global `~/.claude/settings.json` hooks automatically after verifying scoped delivery.
3. **Codex hooks** (only if Codex is installed): installed in `~/.codex/hooks.json` (or `$CODEX_HOME/hooks.json`). On next `codex` start, choose **Trust all and continue**.
4. **Antigravity (`agy`) hooks** (only if `agy` is installed): adds an `"lmux"` group in `~/.gemini/config/hooks.json` while preserving existing custom hooks.

All installers stay available under the lmux app menu and Settings (`⌘,`) → General.

## Verify it works

Ask the user to run `claude`, `codex`, or `agy` in a terminal tab and send a prompt. The sidebar row and bottom Agent HUD should switch to working, then done. Inside the tab, `lmux list --json` prints workspaces, terminal tabs, states, and agent metadata.

## Daily shortcuts

| Action | Keys |
|---|---|
| New workspace | `⌘N` |
| Split right / down | `⌘D` / `⇧⌘D` |
| Close tab / close workspace | `⌘W` / `⇧⌘W` |
| New tab in pane | `⌘T` |
| Switch tab | `⇧⌘[` / `⇧⌘]`, `⌃1`–`⌃8`, `⌃9` last |
| Switch workspace | `⌘1`–`⌘8`, `⌘9` last, `⌃⌘[` / `⌃⌘]` |
| Move between panes | `⌘[` / `⌘]` |
| Zoom focused pane | `⇧⌘↩` |
| Toggle left sidebar | `⌘B` or `⌃⌘S` |
| Toggle Right Inspector | `⌥⌘B` |
| Command Handoff popover | `⌘⇧K` (or 1-click dock icon for single pasteable command) |
| Jump to the agent that needs you | `⇧⌘J` |
| Latest unread notification | `⇧⌘U` |
| History (search past sessions) | `⇧⌘H` |
| Copy / edit & resend / remove a turn (Claude Code) | Hover turn → `⧉` / `✎` / `×` |
| Copy last reply as Markdown | `⌥⌘C` |
| Undo the prompt just sent (Claude Code) | `⌘Z` while the toast is up |
| Find in scrollback | `⌘F` |
| Settings | `⌘,` |

## CLI

```sh
# Workspace & Worker Tab orchestration
lmux list [--json]
lmux new-workspace [--cwd DIR] [--cmd CMD] [--background]
lmux new-tab [--pane ID] [--cwd DIR] [--title T] [--cmd CMD] [--background] [--json]
lmux wait ID [--until idle|done|needs-you|any] [--timeout S] [--json]
lmux read [--pane ID] [--lines N | --viewport | --all] [--json]
lmux send [--pane ID] [--] "text\n"
lmux close ID [--force] [--json]
lmux notify [--title T] "text"

# Right Inspector Terminal (workspace-scoped, non-stealing focus, password-guarded)
lmux inspector status [--workspace ID] [--json]
lmux inspector open [--workspace ID] [--background] [--json]
lmux inspector read [--workspace ID] [--lines N | --viewport | --all] [--json]
lmux inspector send [--workspace ID] [--] "text\n"

# Native SwiftUI Ask Panel (Right Inspector)
lmux ask --file SPEC.json [--timeout S]
```

### Permission boundaries

- **Worker tabs (`lmux new-tab`)**: Single-level ownership. From inside a pane, `send`, `read`, and `close` reach only the worker tabs that pane opened (`send` and `read` also reach the pane itself). Worker tabs cannot open other tabs/workspaces or use `lmux inspector`. Reading/sending refuses while a password prompt is active. Lift cross-pane `send`/`read` only if explicitly needed: `defaults write dev.lmux.app allowCrossPaneSend -bool true`.
- **Inspector terminal (`lmux inspector`)**: Scoped to the caller's workspace; refuses cross-workspace access and password prompts.
- **External callers (outside lmux)**: `send`, `read`, `close`, `new-tab --cmd`, `new-workspace --cmd`, and `inspector send/read` are refused unless Settings → General → **Allow other apps to send input to lmux** is enabled (`defaults write dev.lmux.app allowExternalSend -bool true`).
- **`lmux wait`**: Exits `0` on target state, `1` on `--timeout`, `2` when closed/gone, `3` on errors. Always pass `--timeout`. See [docs/agents.md](agents.md) for worked examples and OSC 7501 (`printf '\e]7501;state=blocked:app=my-agent\e\\'`).

## Configuration

- Reads Ghostty config (`~/.config/ghostty/config`, `config.ghostty`, or `~/Library/Application Support/com.mitchellh.ghostty/config`), then `~/.config/lmux/config` (wins).
- App settings live in `~/Library/Application Support/lmux/settings.plist` (appearance, Liquid Glass / sidebar matching, notifications, reminder delay, restore scrollback, external input toggle).

## Troubleshooting

- **Claude's prompt is a dark band on a light theme**: run `/theme` in Claude Code and choose Auto.
- **Sidebar never updates for `claude`**: ensure the shell startup block is active in `~/.zshrc` / `~/.bashrc` and restart `claude` inside an lmux terminal tab (not inside `tmux`, `screen`, or `script`).
- **Codex shows nothing**: restart `codex` and choose **Trust all and continue**.
- **Antigravity (`agy`) shows nothing**: confirm the `"lmux"` group exists in `~/.gemini/config/hooks.json` via Settings → General.
- **A row is stuck**: right-click it → **Clear Status**.
- **`lmux: lmux is not running`**: launch `lmux.app` first.

## Files written to disk & uninstall

- State: `~/Library/Application Support/lmux/` (`layout.json`, `settings.plist`, `sessions.db`, `archive/`, `scrollback/`, `hooks-pristine/`, sockets, command handoff parse logs).
- Config & prefs: `~/.config/lmux/config`, `~/Library/Preferences/dev.lmux.app.plist`.
- Hooks: lmux startup block in shell rc file, `~/.codex/hooks.json`, and `"lmux"` group in `~/.gemini/config/hooks.json`.
- To uninstall: run the Uninstall Hook actions in lmux, move `lmux.app` to Trash, remove `~/Library/Application Support/lmux` and `~/.config/lmux`, and run `defaults delete dev.lmux.app`.

## Links

- Repository & releases: https://github.com/jamisliao/lmux-pittari
- Upstream project: https://github.com/sooftware/lmux
- Detailed docs: [docs/features.md](features.md) · [docs/agents.md](agents.md) · [scripts/BENCH.md](../scripts/BENCH.md)
