<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.svg">
    <img src="assets/logo.svg" alt="lmux-pittari" width="240">
  </picture>
</p>

<h3 align="center">lmux-pittari — light mux, just right.</h3>

<p align="center">
  A light, native three-pane macOS terminal workbench built for living in Claude Code, Codex, and Antigravity (<code>agy</code>) all day.<br>
  We keep <strong>lmux</strong> in the name to pay homage to <a href="https://github.com/sooftware">@sooftware</a> and <a href="https://github.com/sooftware/lmux">sooftware/lmux</a>;<br>
  <em>pittari</em> (ぴったり, "just right" in Japanese) — built on that ultra-light core with only the daily multi-agent features you actually need, no more and no less.
</p>

<p align="center">
  <a href="https://github.com/jamisliao/lmux-pittari/releases/latest/download/lmux-arm64.dmg">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="assets/download-macos-dark.svg">
      <img src="assets/download-macos.svg" alt="Download app for macOS" width="146" height="60">
    </picture>
  </a>
</p>

<p align="center">
  English | <a href="README.zh-TW.md">繁體中文</a> | <a href="README.ja.md">日本語</a> | <a href="README.ko.md">한국어</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-2E3440?logo=apple&logoColor=white" alt="macOS 14+">
  <img src="https://img.shields.io/badge/built%20on-libghostty-5E81AC" alt="built on libghostty">
  <a href="https://github.com/jamisliao/lmux-pittari/releases/latest"><img src="https://img.shields.io/github/v/release/jamisliao/lmux-pittari?label=release&color=88C0D0" alt="latest release"></a>
  <img src="https://img.shields.io/badge/license-MIT-A3BE8C" alt="MIT">
</p>

<p align="center">
  macOS 14+, Apple Silicon · Fork of <a href="https://github.com/sooftware/lmux">sooftware/lmux</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/pittari-hero-dark.png">
    <img src="assets/screenshots/pittari-hero-light.png" alt="lmux-pittari three-pane Liquid Glass workbench" width="100%">
  </picture>
</p>

---

## Why lmux-pittari?

Modern terminal apps keep getting heavier—packed with full browsers, SSH workspaces, and hundreds of settings. Yet when you spend all day running multiple AI agents in parallel, what you actually need is clear:

- **Low power, zero sluggishness**, staying quiet even with a dozen workspaces open.
- **At-a-glance visibility into every agent's state, subagent progress, and quota reset countdowns**, without juggling tabs or stitching together third-party scripts.
- **Effortless review of agent-written docs and Git diffs**, plus a companion terminal you can pop open and tuck away without squeezing your main terminal width.
- **Safe, smooth command handoffs and file previews**, without interfering with CLI tools you run outside the app.

[sooftware/lmux](https://github.com/sooftware/lmux) already laid down an extraordinary native Swift + libghostty foundation. We intentionally keep **lmux** in the name (as well as `lmux.app` and the `lmux` CLI) to pay homage to its original author, [@sooftware](https://github.com/sooftware). Adding **pittari (ぴったり)** reflects our goal: staying faithful to that light-first philosophy while filling in the exact workflow pieces needed for daily multi-agent development—just right.

---

## What's New in lmux-pittari

### 1. Right Inspector Sidebar (`⌥⌘B` to toggle anytime)

All inspection, preview, prompt confirmation, and companion-shell workflows live in a collapsible right sidebar—open it when you need it, collapse it in one keystroke to give full width back to your center terminal:

- **Inspector Terminal (Sidebar Terminal)**<br>
  Open a dedicated companion shell per workspace right inside the Inspector (starting in the center terminal's current working directory). Instead of splitting your center canvas and wrapping long file paths, collapse the Inspector to restore full width and expand it again later to resume the exact same shell with all output produced while hidden. If a foreground job is still running when you close it, a confirmation prompt protects you from accidental termination.

- **Dual-Track Live File Preview (Markdown / Mermaid / HTML / Plain Text)**<br>
  `⌘`-click any previewable file path in the terminal (supporting relative paths, `:line` suffixes like `docs/design.md:12`, and OSC 8 hyperlinks) to open a contextual menu right at your cursor. The first row displays the resolved full path so you know what you're opening, followed by **Live Preview in Right Sidebar**, **Preview in New Tab**, **Open with Default App**, **Reveal in Finder**, and **Copy Path**.
  - **Markdown**: Renders headings, tables, lists, blockquotes, callouts (`> [!NOTE]`, etc.), relative images, and **offline Mermaid diagrams**. Automatically tracks light/dark appearance; embedded HTML tags are displayed as literal text and never executed.
  - **HTML**: Loads sibling CSS, images, and external CDN scripts—ideal for inspecting agent-generated reports or prototypes. Cookies and web storage are never persisted and are cleared when closed.
  - **Plain Text**: Any file macOS recognizes as plain text (`.txt`, `.sh`, `.yaml`, `.json`, `.log`, `.py`, etc.) renders verbatim in monospace with soft wrapping and **never executes**—even executable shell scripts are read-only.
  - **Live Reload**: Watches the containing directory (handling atomic save-and-rename writes cleanly) so previews refresh automatically as agents edit files while preserving scroll position. Opt-in by design: `WKWebView` is never spun up until you open a preview.

- **Session Documents**<br>
  Collects documents associated with the current session in one list—click any entry to jump straight into live preview.

- **Context Summary (Workspace Digest)**<br>
  Uses on-device Apple Intelligence to incrementally summarize conversation chunks and produce a workspace-level digest that survives `/clear`, while background Git status keeps branch additions/deletions live in the bottom footer.

- **Activity & Telemetry**<br>
  Shows live tool-call streams, background subagent status/elapsed time/token usage, prompt cache metrics, estimated cost, and detailed quota usage.

- **Inspector Ask Panel & Agent CLI (`lmux ask`, `lmux inspector`, Worker Tabs)**<br>
  A native SwiftUI confirmation panel driven by `lmux ask` with zero-token local session context and inline diff citations; plus workspace-scoped `lmux inspector` control and single-level background **Worker Tabs** (`lmux new-tab --background`, `wait`, `read`, `send`, `close`) with password-prompt protection.

<p align="center">
  <img src="assets/screenshots/pittari-inspector-dark.png" alt="lmux-pittari Right Inspector activity, quota, and telemetry panel" width="100%">
</p>

---

### 2. Bottom Glass Command Dock & Native Agent HUD Footer

- **Native Agent HUD Footer (Built-in Claude Code & Codex Usage & Reset Countdowns)**<br>
  Grouped glass capsules along the bottom edge display the active terminal tab's **status, elapsed time, model name, running subagent count, Context Window usage, and Git branch summary**, with native usage and reset tracking:
  - **Claude Code**: Reads official telemetry through a transparent Status Line Bridge (preserving your existing Claude HUD / status line configuration and output) to display **official Context usage, 5-hour and weekly (7-day) quota percentages, and live reset countdowns**. Expired windows automatically show a waiting-for-update state and refresh on the next valid report.
  - **Codex**: Natively reads local rollouts and account rate limits to display **weekly quota percentages and reset countdowns**, accurately scoped by quota group.
  - **Event-Driven, Zero Polling**: Updates only when events arrive; countdowns and elapsed timers tick on the display clock without spawning background processes, re-reading files, or making network requests. On narrow windows, secondary capsules fold gracefully while keeping status, model, and quota countdowns visible.
  - Click any metric in the footer to open and jump directly to the matching tab in the Right Inspector.

- **Session Command Dock (Centered Three-Icon Glass Capsule)**<br>
  Floating cleanly below the center terminal with three one-click actions:
  - **Command Handoff**: Parses suggested commands from Claude Code replies (`lmux-command` fenced blocks and `## Beat Handoff` `next:` directives). A single pasteable command inserts into an empty shell draft in one click (without executing automatically); multiple commands open a popover with direct per-card Paste and Copy actions.
  - **Inspector Terminal Shortcut**: Toggles directly to the Right Inspector's Terminal tab while preserving your workspace shell.
  - **Session Documents Shortcut**: Opens the Right Inspector's Documents tab for instant file preview.

<p align="center">
  <img src="assets/screenshots/pittari-hud-dock-dark.png" alt="lmux-pittari Bottom Agent HUD footer and Session Command Dock popover" width="100%">
</p>

---

### 3. Apple Liquid Glass Three-Pane Workbench & Left Sidebar

- **Dual-Theme Apple Liquid Glass Design System**<br>
  Ships with **High-Key Crystal** (light) and **Obsidian Midnight** (dark) glass themes, paired with a centered titlebar capsule (status indicator, workspace name, Git branch, and directory path). Resizing sidebars, panes, or the notification bar automatically engages drag-degradation to keep motion silky smooth, while respecting macOS **Reduce Transparency** and **Reduce Motion**.

- **Sidebar Tab Tree**<br>
  Workspaces appear as rounded glass cards with status filters and a disclosure arrow—expand any workspace to inspect every tab's type (terminal or preview), title, and individual agent status, click to switch or close, and drag workspaces to reorder with their tab tree intact.

- **Sidebar Notification Bar**<br>
  A persistent, vertically resizable notification bar pinned to the bottom of the sidebar displays recent alerts as glass cards (task name, workspace, and message summary) and highlights the latest notification from the focused tab.

---

### 4. First-Class Multi-Agent Support (Claude Code / Codex / Antigravity)

- **Antigravity (`agy` CLI) First-Class Integration**<br>
  Joins Claude Code and Codex with full lifecycle hooks, sidebar and footer status tracking, needs-input notifications, and automatic session resume on relaunch (`agy --resume`), while cleanly coexisting with any custom hooks already in `~/.gemini/config/hooks.json`.

- **Richer Agent State Tracking**<br>
  Subscribes to Claude Code compaction events—displaying `Compacting` while `/compact` runs and restoring the prior state afterward—and keeps tabs in the working state while background subagents are still running.

- **Session-Scoped Hooks**<br>
  Scopes hooks strictly to `lmux-pittari` terminal tabs so agents you run in external terminals or IDEs are never affected, with automatic migration from legacy global hooks.

---

## Inherited from lmux

- **Light & Native**: Built in Swift on libghostty with zero Electron. Hidden, minimized, or occluded windows stop drawing and release GPU memory; CI enforces strict idle and busy CPU budgets.
- **Quit, Update, Reboot—It All Comes Back**: Restores workspaces, splits, folders, and active Claude Code, Codex, and Antigravity sessions automatically. Closed one last week? Hit `⇧⌘H` for History.
- **Never Wraps Your CLI**: Listens strictly through hooks and OSC 7501 without altering `claude`, `codex`, or `agy`. Press `⇧⌘J` to jump straight to whichever agent needs you.
- **Take Back a Prompt (Claude Code)**: Hover any turn and click `×` to rewind, `✎` to edit and resend, or hit `⌘Z` while the toast is visible—no session restart required.
- **One-Click cmux Import**: Brings over your theme, fonts, keybindings, and open workspaces/sessions, with full Undo Import support.
- **Rock-Solid CJK / IME Support**: Proper inline composition caret, wide-character alignment, arrow-key handling, and working `⌃C` for Traditional/Simplified Chinese (Zhuyin, Pinyin), Japanese, and Korean input.

See **[all features](docs/features.md)** for the full breakdown.

---

## Installation

### Download (macOS 14+, Apple Silicon)

Download the latest `lmux-arm64.dmg` (or `.zip`) from [GitHub Releases](https://github.com/jamisliao/lmux-pittari/releases), open it, and drag `lmux.app` into `Applications`.

### Build from Source

See [App/README.md](App/README.md).

---

## Everyday Usage & Shortcuts

On first launch, `lmux-pittari` offers to import your cmux setup if detected, then walks you through installing hooks for Claude Code, Codex, and Antigravity—showing the exact config diff before touching any file.

Every default shortcut can be overridden via `keybind` in your Ghostty config:

| To do this | Press / Action |
|---|---|
| New workspace | `⌘N` |
| Split right / down | `⌘D` / `⇧⌘D` |
| Close tab / close workspace | `⌘W` / `⇧⌘W`, or `×` on a hovered row |
| New tab in pane | `⌘T` |
| Switch tab | `⇧⌘[` / `⇧⌘]`, `⌃1`–`⌃8`, `⌃9` for last |
| Switch workspace | `⌘1`–`⌘8`, `⌘9` for last, `⌃⌘[` / `⌃⌘]` |
| Expand workspace tab tree | Click the disclosure arrow on a sidebar row |
| Reorder workspaces | Drag a sidebar row |
| Move focus between panes | `⌘[` / `⌘]` |
| Zoom focused pane | `⇧⌘↩` |
| Toggle left sidebar | `⌘B` or `⌃⌘S` |
| Toggle Right Inspector | `⌥⌘B` |
| Preview file in terminal (`.md` / `.html` / plain text) | `⌘`-click path → Right Sidebar or New Tab preview |
| Open bottom glass dock (Handoff / Inspector Terminal / Docs) | Click the centered three-icon glass capsule |
| Jump to the agent that needs you | `⇧⌘J` |
| Latest unread / recent notifications | `⇧⌘U`, click the bell, or drag up the sidebar notification bar |
| Reset a row's status manually | Right-click row → **Clear Status** |
| Search past sessions (History) | `⇧⌘H` |
| Copy / edit & resend / remove a turn | Hover turn → `⧉` / `✎` / `×` |
| Copy last reply as Markdown | `⌥⌘C` |
| Undo the prompt you just sent | `⌘Z` while the toast is up |
| Find in scrollback | `⌘F` |
| Settings (theme, font, hooks, etc.) | `⌘,` |

---

## Benchmarks

Measured on Apple M2 Pro (macOS 27.3.1) with `lmux-pittari` release build (`521-8735eea`, arm64) following [scripts/BENCH.md](scripts/BENCH.md): **10 workspaces × 2 panes = 20 live idle shells**, 15 s settle + 60 s sample, median of 3 fresh launches (`scripts/bench.sh --workspaces 10 --reps 3`).

| Metric | Foreground | Background (`LMUX_HEADLESS_BACKGROUND=1`) |
|---|---:|---:|
| App bundle size | 35.0 MB | 35.0 MB |
| Panes / Live shells | 20 / 20 | 20 / 20 |
| Memory footprint (median, min–max) | **97 MB** (97–98 MB) | **79 MB** (79–80 MB) |
| Idle CPU 60 s mean (median, min–max) | **0.16%** (0.09–0.25%) | **0.11%** (0.07–0.28%) |
| Launch time (median) | **0.56 s** | **0.58 s** |

`WKWebView` stays unloaded until you open a preview (`xpc_webkit = 0 MB`), and occluded windows release GPU memory automatically (97 MB → 79 MB). Child shell processes are excluded from app totals per [scripts/BENCH.md](scripts/BENCH.md).

---

## Contributing

Every change is checked against these principles:

- **Light first**: Features that add weight without daily value get cut; CI fails any PR that exceeds idle CPU budgets.
- **Never wrap agent CLIs**: Integrations rely strictly on hooks, status line bridges, and files agents already write—never altering `claude`, `codex`, or `agy`.
- **Calm UI**: One notification per event, no unnecessary blinking unless something genuinely needs your attention.

Pull requests from typo fixes to full modules are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for build and test instructions, and open an issue first before proposing a major feature.

---

## FAQ

**Is this a cmux fork?**  
No. `lmux-pittari` is a fork of [sooftware/lmux](https://github.com/sooftware/lmux), built natively in Swift on libghostty with no cmux code.

**Why not Ghostty + tmux?**  
Ghostty + tmux is a great setup, but it doesn't give you a sidebar with live agent status and tab trees, a collapsible Right Inspector (companion terminal, live file preview, Git diff, telemetry, Ask panel), a native footer HUD with quota reset countdowns, prompt rewind, or automatic session resume across restarts.

**Which AI agents are supported? What about other CLIs?**  
**Claude Code**, **Codex**, and **Antigravity (`agy`)** are first-class citizens. Any other CLI can report status and trigger notifications with a single escape sequence (OSC 7501): `printf '\e]7501;state=blocked:app=my-agent\e\\'` ([details](docs/agents.md#any-agent-osc-7501)).

**Linux or Windows?**  
No. `lmux-pittari` is built natively on macOS AppKit / SwiftUI and libghostty.

**Does it phone home?**  
No. `lmux-pittari` itself makes no network calls—no telemetry, no crash reports. Footer usage and reset info come strictly from local events and official CLI outputs. Only when you explicitly open a `.md` or `.html` preview does macOS `WKWebView` load remote images or scripts referenced by that file. See [docs/features.md](docs/features.md#what-does-lmux-write-to-disk-and-how-do-i-remove-it) for everything written to disk and how to remove it.

---

## Acknowledgements

- [sooftware/lmux](https://github.com/sooftware/lmux) by [@sooftware](https://github.com/sooftware) — the original project and foundation this fork is built on; we keep `lmux` in the name to pay homage to its creator
- [Ghostty](https://github.com/ghostty-org/ghostty) and libghostty — for the rock-solid native terminal engine
- [cmux](https://github.com/manaflow-ai/cmux) — for the original workflow and layout inspiration

<p align="center">
  If lmux-pittari ever saved you from a misplaced prompt or made multi-agent work feel just right, a star helps others find the project.<br><br>
  <a href="https://github.com/jamisliao/lmux-pittari"><img src="https://img.shields.io/github/stars/jamisliao/lmux-pittari?style=social" alt="Star lmux-pittari on GitHub"></a>
</p>

<sub>MIT. Not affiliated with cmux, Ghostty, Anthropic, OpenAI, or Google; their names are used only to describe what lmux-pittari works with. Third-party licenses are in <a href="App/THIRD_PARTY_NOTICES.md">THIRD_PARTY_NOTICES</a>, also shipped inside lmux.app.</sub>
