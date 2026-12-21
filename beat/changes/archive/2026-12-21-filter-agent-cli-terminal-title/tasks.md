# Filter Agent CLI Terminal Title Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Filter out agent CLI launch and resume commands (e.g., `claude --resume <id>`, `agy --resume <id>`, `codex resume <id>`, with optional flags, binary paths, or leading `KEY=VAL` / `env` prefixes) from `Pane.terminalTitle` so restored workspaces, sidebar tab rows, and pane tab strips fall back to the working directory folder name instead of displaying raw resume commands.

**Architecture:** `Pane.terminalTitle` in `App/Sources/LmuxUI/Model.swift` currently filters only exact matches against `["claude code", "claude", "codex", "agy", "antigravity"]`, allowing shell `preexec` titles from restored resume commands to leak into `shellTitle` → `headerTitle` → `Workspace.baseTitle` / `SidebarTabs` / `Pane Tab Strip`. We will add a focused helper `Pane.isGenericAgentTitle(_:)` evaluated on the cleaned (untruncated) terminal title before `displayTitle` caps it at 48 characters, and add behavior tests covering all three scenarios in `App/Sources/lmux-apptest/SidebarTabs.swift`.

**Tech Stack:** Swift 6 / AppKit / SwiftUI (`LmuxUI`, `lmux-apptest`)

## Quality Principles

**Testing:** Tests verify observable behavior (`ws.title`, `ws.titleIsFolder`, `ws.headerMeta`, `ws.tabItems(selected:)`, `ws.headerTitles()`, `pane.headerTitle`) across all three Gherkin scenarios, not internal helper wiring.

**Code:** Keep the helper small, pure, and local to `Pane` in `App/Sources/LmuxUI/Model.swift`.

## Global Constraints

- Filter generic agent names (`claude code`, `claude`, `codex`, `agy`, `antigravity`) and agent CLI invocations (`claude`, `codex`, `agy`, `antigravity` with flags `-...` or `resume` subcommand, optional leading `KEY=VAL` env assignments / `env`, and optional binary path prefix).
- Evaluate before 48-character title truncation so long resume commands with flags or env prefixes are still filtered.
- Preserve non-agent foreground commands (e.g. `vim notes.md`) and non-CLI descriptive titles containing agent words (e.g. `running claude`, `Claude fix login`, `claude fix login`).
- Preserve manual pane and workspace titles (`titleState.isManual`, `customTitle`) over terminal title filtering.
- Keep all scenario traceability annotations (`@feature`, `@scenario`, `@covered-by`) valid under `lint-features.mjs --require-covered-by`.

---

### Task 1: Filter agent CLI launch/resume commands in `Pane.terminalTitle` (`@behavior`)

**Files:**
- Modify: `App/Sources/LmuxUI/Model.swift:441-452`
- Test: `App/Sources/lmux-apptest/SidebarTabs.swift`
- Modify: `beat/changes/archive/2026-12-21-filter-agent-cli-terminal-title/features/filter-agent-cli-terminal-title.feature` (add `# @covered-by: App/Sources/lmux-apptest/SidebarTabs.swift`)

**Interfaces:**
- Consumes: `Pane.cleanTitle(_:)`, `Pane.stripLeakedSuffix(_:)`, `Pane.isPathTitle(_:)`, `Pane.cwdTitle`
- Produces: `static func isGenericAgentTitle(_ raw: String) -> Bool` on `Pane` (used by `Pane.terminalTitle`)

- [x] **Step 1: Write the failing behavior tests with `@feature` / `@scenario` annotations in `App/Sources/lmux-apptest/SidebarTabs.swift`**

Add a `r.section = "agent resume terminal title"` block in `runSidebarTabs()` covering:
1. `@scenario: 重啟還原執行 agent 續接指令的終端機 tab 時退回顯示工作目錄名稱`:
   - Single-tab and 2-tab workspace cases (`cwd = "/tmp/lmux-agent-title-proj"`):
     - `claude --resume 3683f243-2612-4629-aeff-fec9fd8bf388`
     - `claude --model opus --permission-mode auto --resume 90d01225-c050-4dae-b1bf-f54ecc763cda` (> 48 chars)
     - `agy --resume bdf15cfa-dccc-4ec8-8b5a-6e0449cbd8c5`
     - `antigravity --resume bdf15cfa-dccc-4ec8-8b5a-6e0449cbd8c5`
     - `codex resume 019c1234-5678-7000-8000-000000000001`
     - `codex -m o3 resume 019c1234-5678-7000-8000-000000000001`
     - `CLAUDE_CONFIG_DIR=/tmp/c /opt/homebrew/bin/claude --resume 3683f243-2612-4629-aeff-fec9fd8bf388`
     - `./bin/claude --resume 3683f243-2612-4629-aeff-fec9fd8bf388`
     - `env FOO=bar agy --resume bdf15cfa-dccc-4ec8-8b5a-6e0449cbd8c5`
     - `✳ claude --resume 3683f243-2612-4629-aeff-fec9fd8bf388`
     - `✳ Claude Code` (existing generic regression)
   - Verify `ws.title`, `ws.titleIsFolder == true`, `ws.headerMeta.path == nil` (when `branch == nil`), `ws.tabItems(selected: true)` titles, `ws.headerTitles()` titles (including 2-tab workspace), and `pane.headerTitle` all fall back to `"lmux-agent-title-proj"`.
2. `@scenario: 一般前景指令與包含 agent 字樣的非 CLI 標題仍維持顯示`:
   - `vim notes.md`, `running claude`, `Claude fix login`, `claude fix login`
   - Verify `ws.title`, `pane.headerTitle`, and `ws.tabItems(selected: true)` keep the terminal title.
3. `@scenario: 手動重新命名的 tab 與 workspace 不受終端機標題過濾影響`:
   - Manual pane rename (`c.renamePane(pane, to: "my-task")`) with `ws.customTitle == nil` and `pane.title = "claude --resume 3683f243-2612-4629-aeff-fec9fd8bf388"` -> verify `ws.title`, `pane.headerTitle`, `ws.tabItems(selected: true)`, and `ws.headerTitles()` all show `"my-task"`.
   - Manual workspace rename (`ws.customTitle = "my-workspace"`) with pane not manually renamed and `pane.title = "claude --resume 3683f243-2612-4629-aeff-fec9fd8bf388"` -> verify `ws.title == "my-workspace"` while `pane.headerTitle` falls back to `"lmux-agent-title-proj"`.

- [x] **Step 2: Run the test suite to verify it fails (RED)**

Run: `App/scripts/apptest.sh --sidebar-tabs`
Expected: FAIL on the new agent resume title assertions (`claude --resume ...` / `agy --resume ...` / `codex resume ...` currently returned instead of folder name).

- [x] **Step 3: Implement `Pane.isGenericAgentTitle(_:)` in `App/Sources/LmuxUI/Model.swift`**

In `App/Sources/LmuxUI/Model.swift`, update `terminalTitle` to check `Pane.isGenericAgentTitle(cleaned)` on `Pane.stripLeakedSuffix(Pane.cleanTitle(title))` before capping, where `isGenericAgentTitle` filters:
- Exact generic names (case-insensitive): `claude code`, `claude`, `codex`, `agy`, `antigravity`
- CLI invocations after skipping leading `env` and `KEY=VALUE` assignments: executable basename in `["claude", "codex", "agy", "antigravity"]` (exact lowercase) followed by a CLI flag (`-...`) or `resume` subcommand.

- [x] **Step 4: Add `# @covered-by:` annotations to the feature file**

Add `# @covered-by: App/Sources/lmux-apptest/SidebarTabs.swift` to all three scenarios in `beat/changes/archive/2026-12-21-filter-agent-cli-terminal-title/features/filter-agent-cli-terminal-title.feature`.

- [x] **Step 5: Run tests and Beat linters to verify everything passes (GREEN)**

Run:
- `App/scripts/apptest.sh --sidebar-tabs`
- `node /Users/jamis.liao/.agents/skills/upbeat-design/scripts/lint-features.mjs --require-covered-by beat/changes/archive/2026-12-21-filter-agent-cli-terminal-title/features/*.feature`
Expected: PASS (0 failures, 0 lint errors).

- [x] **Step 6: Commit**

Commit code, tests, and updated feature annotations cleanly on `beat/filter-agent-cli-terminal-title`.
