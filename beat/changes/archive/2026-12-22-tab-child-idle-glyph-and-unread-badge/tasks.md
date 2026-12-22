# Tab Child Idle Glyph and Unread Badge Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show a light gray hollow circle for `.idle` terminal tab sub-rows and replace every agent state glyph with `Badge(count: unread)` whenever `unread > 0`, while keeping preview tabs blank and `.needsInput` as a filled blue dot when `unread == 0`.

**Architecture:** `StateIndicator` and `StateGlyph` in `App/Sources/LmuxUI/Sidebar.swift` are used only by `SidebarTabChildRow` (`App/Sources/LmuxUI/SidebarTabs.swift`), which already gates rendering behind `if !item.isPreview`. Updating `StateGlyph` for `.idle` and simplifying `StateIndicator.plain` to check `unread > 0` across all `AgentDisplay` cases keeps the change localized to a single view file and its apptest file.

**Tech Stack:** Swift / SwiftUI / AppKit, `LmuxTokens`, `lmux-apptest` (`App/scripts/apptest.sh --sidebar-tabs`)

## Global Constraints

- Only change Tab sub-row rendering through `StateGlyph` and `StateIndicator` in `App/Sources/LmuxUI/Sidebar.swift` (do not alter `WorkspaceStatusPill`).
- Preview tabs (`item.isPreview == true`) must show neither a status glyph nor an unread badge.
- `.needsInput` with `unread == 0` stays a 7×7 solid `stateNeedsInput` circle.
- Keep `// @feature:` and `// @scenario:` annotations in `App/Sources/lmux-apptest/SidebarTabs.swift` aligned with `beat/changes/archive/2026-12-22-tab-child-idle-glyph-and-unread-badge/features/sidebar-tab-tree.feature`.

## Quality Principles

**Testing:** Tests verify behavior (return values, state changes, responses), not wiring.
If the main assertion is `toHaveBeenCalledWith`, rewrite to assert on the function's output.

**Code:** No single new file exceeds ~300 lines. If it grows past that, split into focused sub-modules.

---

### Task 1: Render idle hollow circle and unread badge replacement in Tab sub-rows

**Files:**
- Modify: `App/Sources/LmuxUI/Sidebar.swift:541-606`
- Test: `App/Sources/lmux-apptest/SidebarTabs.swift:175-184`, `App/Sources/lmux-apptest/SidebarTabs.swift:248-278`

**Interfaces:**
- Consumes: `AgentDisplay` (`.idle`, `.running(String?)`, `.needsInput(String?)`, `.done(String?)`, `.failed(String?)`), `Badge(count: Int)`, `LmuxTokens.Colors.textTertiary`, `LmuxTokens.Colors.stateNeedsInput`
- Produces:
  - `StateGlyph(display: .idle)` renders `Circle().stroke(T.Colors.textTertiary.color, lineWidth: 1).frame(width: 6, height: 6)` inside the 12×12 slot.
  - `StateIndicator.plain` renders `Badge(count: unread)` for any `AgentDisplay` when `unread > 0`, otherwise `StateGlyph`.

- [x] **Step 1: Update render and content checks in `App/Sources/lmux-apptest/SidebarTabs.swift` (RED)**

  - In `tab tree: content` (`SidebarTabs.swift:178-184`), update line 178 description to `閒置的 tab：狀態為 idle`, and exercise an unfocused terminal pane with `done.unread = 2` (resetting `done.unread = 0` after the check) through `t.tabItems(selected: true)` to verify `item(done)?.unread == 2` while `item(idle)?.unread == 0`.
  - In `tab tree: render` annotation header (`SidebarTabs.swift:248-252`), add:
    `// @scenario: 有未讀通知的終端機 tab 以未讀數字徽章取代狀態圖示`
  - Add `shotRep` and `hasVisiblePixels` helpers inside `tab tree: render`, and add checks covering:
    - `Tab 子列顯示該 tab 自己的 agent 狀態` — light & dark `StateGlyph(display: .idle)` has visible pixels with transparent center (`alpha < 0.05`); light & dark `StateGlyph(display: .needsInput(nil))` has opaque center (`alpha > 0.5`); idle terminal `SidebarTabChildRow` trailing slice has visible pixels.
    - `預覽 tab 的 Tab 子列沒有狀態圖示` — preview `SidebarTabChildRow` trailing slice has no visible pixels, both with `display: .idle, unread: 0` and with `display: .done(nil), unread: 2`.
    - `有未讀通知的終端機 tab 以未讀數字徽章取代狀態圖示` — assert `Badge(count: 2)` itself renders visible pixels in both light and dark modes; for all five states (`idle`, `running(nil)`, `done(nil)`, `failed(nil)`, `needsInput(nil)`) plus `.running(nil)` with `waiting: true`, verify `StateIndicator(display: state, unread: 2, pulse: false, reduceMotion: true, waiting: waiting)` equals `Badge(count: 2)` and differs from `unread: 0`; also render a terminal `SidebarTabChildRow` with `display: .done(nil), unread: 2` and verify it differs from `unread: 0` and has visible trailing pixels.

- [x] **Step 2: Run `--sidebar-tabs` to confirm the new checks fail before production changes**

  Run: `App/scripts/apptest.sh --sidebar-tabs`
  Expected: FAIL on the idle hollow circle check and `.running` / `.done` / `.failed` unread badge replacement checks.

- [x] **Step 3: Implement minimal change in `App/Sources/LmuxUI/Sidebar.swift`**

  In `StateIndicator` (`App/Sources/LmuxUI/Sidebar.swift:542-571`), update the doc comment for `unread` and replace the `switch display` inside `plain` with:
  ```swift
  if unread > 0 {
      Badge(count: unread)
  } else {
      StateGlyph(display: display, emphasized: unattended, waiting: waiting)
  }
  ```
  In `StateGlyph` (`App/Sources/LmuxUI/Sidebar.swift:598-603`), replace `EmptyView()` in `case .idle:` with:
  ```swift
  Circle()
      .stroke(T.Colors.textTertiary.color, lineWidth: 1)
      .frame(width: 6, height: 6)
  ```

- [x] **Step 4: Run `--sidebar-tabs` and Beat lint checks**

  Run:
  ```bash
  App/scripts/apptest.sh --sidebar-tabs
  node /Users/jamis.liao/.agents/skills/upbeat-design/scripts/lint-features.mjs --require-covered-by beat/changes/archive/2026-12-22-tab-child-idle-glyph-and-unread-badge/features/sidebar-tab-tree.feature
  ```
  Expected: `--sidebar-tabs` exits 0 and `--sidebar-tabs-restore` exits 0 (`5/5` checks passed); `lint-features.mjs` reports 0 errors and 0 warnings.

- [x] **Step 5: Commit implementation and tests**

  ```bash
  git add App/Sources/LmuxUI/Sidebar.swift App/Sources/lmux-apptest/SidebarTabs.swift
  git commit -m "feat(sidebar-tabs): show idle hollow circle and replace glyphs with unread badge"
  ```
