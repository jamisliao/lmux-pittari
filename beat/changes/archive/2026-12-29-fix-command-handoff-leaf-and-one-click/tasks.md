# fix-command-handoff-leaf-and-one-click Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix `TranscriptIndex`/`Transcript` missing the final assistant reply (and its `lmux-command`) when parallel tool calls fork behind a non-explicit `last-prompt` leaf, and streamline Command Handoff from 3 clicks to 1 click for single pasteable commands (and direct per-card paste for multiple commands).

**Architecture:** Both `TranscriptIndex` and `Transcript` in `Core/Sources/LmuxTranscript` share the same `leafIndex` resolution logic; adding a same-turn sibling continuation check (`last > at` and identical enclosing human prompt) fixes parallel tool-call forks without affecting explicit or non-explicit rewinds. In `App/Sources/LmuxUI`, `SessionCommandDockView`'s command button delegates to a 1-click fast path (`handleCommandDockButtonTap()`) when `items.count == 1` and the item is pasteable, while `⌘⇧K` (`toggleCommandHandoffPopover()`) intentionally opens the popover with the first pasteable item pre-selected for keyboard navigation (`↑`/`↓`/`Enter`/`Esc`), and `SessionCommandHandoffView` replaces the two-step "選取 + 底部貼入" flow with direct per-card "貼入" buttons.

**Tech Stack:** Swift 6 (`swift-version 5` targets), AppKit, SwiftUI, SwiftPM (`Core` XCTest suite + `App` `LmuxUI`/`LmuxTerminal`/`lmux-apptest`).

## Global Constraints

- `beat/changes/fix-command-handoff-leaf-and-one-click/features/session-command-dock.feature` is the behavioral source of truth.
- Never execute a pasted command automatically: pasted drafts must always stop in Claude Code's input box with a single `!` Shell prefix and wait for user Enter.
- Never overwrite existing user input in Claude Code's input box; fall back to clipboard copy (`.copyOnly`) when input state cannot be verified blank.
- Never break explicit or non-explicit `/rewind` leaf selection in `TranscriptIndex` / `Transcript`.
- All `lmux.app` release builds must be signed with `LMUX_CODESIGN_IDENTITY="lmux Local Code Signing"`.

## Quality Principles

**Testing:** Tests verify behavior (return values, state changes, responses), not wiring.
If the main assertion is `toHaveBeenCalledWith`, rewrite to assert on the function's output.

**Code:** No single new file exceeds ~300 lines. If it grows past that, split into focused sub-modules.

---

### Task 1: Fix `leafIndex` for Parallel Tool-Call Sibling Branches in `LmuxTranscript`

**Files:**
- Modify: `Core/Sources/LmuxTranscript/TranscriptIndex.swift:308-330`
- Modify: `Core/Sources/LmuxTranscript/Transcript.swift:198-222`
- Test: `Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift`
- Modify: `beat/changes/fix-command-handoff-leaf-and-one-click/features/session-command-dock.feature` (add `# @covered-by: Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift` above `平行工具呼叫造成對話鏈分岔時仍辨識最終回覆中的待確認指令`)

**Interfaces:**
- Consumes: `TranscriptIndex.update()`, `TranscriptIndex.turns`, `TranscriptIndex.reply(_:)`, `Transcript.turns()`, `CommandHandoff.extract(from:)`
- Produces: Accurate `leafIndex` resolution in both `TranscriptIndex` and `Transcript` (including incremental `update()` appends) so parallel tool-call sibling branches after a non-explicit `last-prompt` still resolve to the turn's final assistant reply.

- [x] **Step 1: Write the failing unit tests in `Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift`**

Add `testParallelToolCallSiblingLastPromptStillExtractsFinalReplyCommand()` (annotated with `// @feature: session-command-dock.feature` and `// @scenario: 平行工具呼叫造成對話鏈分岔時仍辨識最終回覆中的待確認指令`) covering:
1. Full-file parse AND incremental `TranscriptIndex.update()` (write lines 1–5 with non-explicit `last-prompt` pointing to sibling `r1`, call `update()`, then append lines 6–7 with `r2` + final assistant reply `a3` containing ```` ```lmux-command\nlms load gemma-4-31b-mlx-mtp-bridge\n``` ````, call `update()` again).
2. Assert on both `TranscriptIndex(url:)` (`turns.last?.hasReply == true`, `CommandHandoff.extract(from: reply)` contains `lms load gemma-4-31b-mlx-mtp-bridge`) and `Transcript.load(from:)` (`turns().last?.replyText` contains the command).
3. Negative control: non-explicit `last-prompt` pointing to Turn 1 when Turn 2 was written *before* the `last-prompt` still stays on Turn 1 (rewind preserved).

Also add `# @covered-by: Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift` above `平行工具呼叫造成對話鏈分岔時仍辨識最終回覆中的待確認指令` in `beat/changes/fix-command-handoff-leaf-and-one-click/features/session-command-dock.feature`.

- [x] **Step 2: Run `swift test --package-path Core --filter CommandHandoffTests` to verify it fails**

Run: `swift test --package-path Core --filter CommandHandoffTests`
Expected: FAIL (`hasReply` is `false` on Turn 1 because `leafIndex` stops at `r1`).

- [x] **Step 3: Implement the minimal `leafIndex` fix in `TranscriptIndex.swift` and `Transcript.swift`**

In `Core/Sources/LmuxTranscript/TranscriptIndex.swift`:
```swift
    /// Nearest enclosing human prompt above `i` (stopping at compact boundary or root).
    private func enclosingHumanPrompt(of i: Int) -> Int? {
        var cur: Int? = i
        var seen = Set<Int>()
        while let j = cur, seen.insert(j).inserted {
            let n = nodes[j]
            if n.isHumanPrompt { return j }
            if n.isCompactBoundary { return nil }
            cur = n.parent.flatMap { byUuid[$0] }
        }
        return nil
    }
```
And in `leafIndex` right before `return target`:
```swift
        if let last = lastChain, last > at,
           let targetPrompt = enclosingHumanPrompt(of: target),
           enclosingHumanPrompt(of: last) == targetPrompt {
            return last
        }
        return target
```
Mirror the exact same `enclosingHumanPrompt(of:)` check in `Core/Sources/LmuxTranscript/Transcript.swift` right before `return target` (`last > at`, `Self.isHumanPrompt(entries[j])`, `entries[j].isCompactBoundary`).

- [x] **Step 4: Run full `Core` test suite to verify pass and no rewind regressions**

Run: `swift test --package-path Core`
Expected: ALL tests PASS (including existing rewind tests and new parallel tool-call tests).

- [x] **Step 5: Commit Task 1**

```bash
git add Core/Sources/LmuxTranscript/TranscriptIndex.swift Core/Sources/LmuxTranscript/Transcript.swift Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift beat/changes/fix-command-handoff-leaf-and-one-click/features/session-command-dock.feature
git commit -m "fix(transcript): follow same-turn sibling continuation after non-explicit last-prompt"
```

---

### Task 2: One-Click Command Handoff Paste & Direct Per-Card Paste UI

**Files:**
- Modify: `App/Sources/LmuxUI/SessionCommandHandoffView.swift:70-105, 220-275, 320-335, 410-514`
- Modify: `App/Sources/LmuxUI/SessionCommandDockView.swift:340-360, 520-528`

**Interfaces:**
- Consumes:
  - `LmuxController.renderedCommandHandoffItems` (live getter reading `activeCommandHandoffSourcePane?.commandHandoffs.items`, always current even while popover is closed)
  - `LmuxController.activeCommandHandoffSourcePane` (`model.commandDockPane`)
  - `LmuxController.deliverCommandHandoff(_:on:)` (works identically whether popover is open or closed)
  - `LmuxController.pasteCommandHandoffFromPanel(_:)` (pastes the passed `item` directly without requiring `selectedItemID == item.id`, and handles `.pasted`, `.copyOnly`, `.ignoredStale`)
  - `LmuxController.isCommandPasteable(_:)`
- Produces:
  - `LmuxController.handleCommandDockButtonTap()` (contract for dock `⌘` icon tap):
    - If popover is already open → closes popover.
    - Else if `items.count == 1`, `Self.isCommandPasteable(item.handoff.kind)`, and `let pane = activeCommandHandoffSourcePane`:
      - `.pasted`: announces `"已貼入 Claude Code 草稿，按 Enter 才會送出"` and returns focus to source pane (`exitCommandDockFocus()`) without opening the popover.
      - `.copyOnly`: opens popover with `statusMessage = "目前無法直接貼入，已複製到剪貼簿（可用 ⌘V 貼上）"` so user sees feedback and can copy.
      - `.ignoredStale`: opens popover, syncs source, and sets `statusMessage = "候選已隨最新對話更新，請重新確認"`.
    - Else (0 items, multiple items, mixed `1 pasteable + 1 non-pasteable`, or single non-pasteable item such as `beatNext` / `ambiguous`): opens popover via `openCommandHandoffPopover()`.
  - `LmuxController.toggleCommandHandoffPopover()` (preserved contract for keyboard shortcut `⌘⇧K`): always opens/closes popover; `openCommandHandoffPopover()` auto-selects the first pasteable item so `↑`/`↓`/`Enter`/`Esc` keyboard navigation works smoothly without a `"選取"` button.
  - `SessionCommandHandoffView`:
    - Each pasteable card shows a prominent `"貼入"` button (`accessibilityIdentifier("handoff-paste-\(item.id)")`) calling `controller?.pasteCommandHandoffFromPanel(item)` alongside `"複製"` (`accessibilityIdentifier("handoff-copy-\(item.id)")`).
    - Preserves `commandHandoffPanel.statusMessage` banner (for `.copyOnly` / `.ignoredStale` / copy feedback).
    - Simplifies bottom footer to a single hint line `"貼入為 Shell 草稿，按 Enter 才會送出"` gated strictly on `items.contains(where: { LmuxController.isCommandPasteable($0.handoff.kind) })`.

- [x] **Step 1: Implement `handleCommandDockButtonTap()`, auto-selection, and verify `pasteCommandHandoffFromPanel(_:)` + keyboard `↑`/`↓`/`Enter`/`Esc` in `SessionCommandHandoffView.swift`**

Add `public func handleCommandDockButtonTap()` on `LmuxController`:
```swift
    public func handleCommandDockButtonTap() {
        if commandHandoffPanel.isOpen {
            closeCommandHandoffPopover(returnFocusToDock: true)
            return
        }
        let items = renderedCommandHandoffItems
        if items.count == 1,
           let item = items.first,
           Self.isCommandPasteable(item.handoff.kind),
           let pane = activeCommandHandoffSourcePane {
            switch deliverCommandHandoff(item, on: pane) {
            case .pasted:
                let msg = "已貼入 Claude Code 草稿，按 Enter 才會送出"
                announceCommandHandoff(msg)
                exitCommandDockFocus()
                return
            case .copyOnly:
                openCommandHandoffPopover()
                let msg = "目前無法直接貼入，已複製到剪貼簿（可用 ⌘V 貼上）"
                commandHandoffPanel.statusMessage = msg
                announceCommandHandoff(msg)
                return
            case .ignoredStale:
                openCommandHandoffPopover()
                syncOpenCommandHandoffSourceIfNeeded()
                let msg = "候選已隨最新對話更新，請重新確認"
                commandHandoffPanel.statusMessage = msg
                announceCommandHandoff(msg)
                return
            }
        }
        openCommandHandoffPopover()
    }
```
In `openCommandHandoffPopover()`, after `resetTransientSelection(...)`, auto-select the first pasteable item and highlight its index so `⌘⇧K` → `Enter` and `↑`/`↓` work cleanly:
```swift
        let items = state?.items ?? []
        if let firstIdx = items.firstIndex(where: { Self.isCommandPasteable($0.handoff.kind) }) {
            commandHandoffPanel.highlightedIndex = firstIdx
            commandHandoffPanel.selectedItemID = items[firstIdx].id
        }
```
Update stale message in `pasteCommandHandoffFromPanel(_:)` from `"候選已隨最新對話更新，請重新選擇"` to `"候選已隨最新對話更新，請重新確認"`, and verify `pasteCommandHandoffFromPanel(_:)` uses its `item` parameter directly (not `selectedItemID`).

- [x] **Step 2: Wire `SessionCommandDockView.swift` `onCommand` to `handleCommandDockButtonTap()` and update accessibility hint**

In `App/Sources/LmuxUI/SessionCommandDockView.swift`:
- Line 525: replace `self.toggleCommandHandoffPopover()` with `self.handleCommandDockButtonTap()`.
- In `updateCommandCount` / `syncCommandDockState`: when `items.count == 1` and pasteable, set `commandButton.toolTip` to reflect 1-click paste (e.g., `"點擊一次直接貼入待確認指令草稿 (⌘⇧K 開啟清單)"`).

- [x] **Step 3: Replace per-card `"選取"` + bottom `"貼入 Claude Code"` with direct per-card `"貼入"` in `SessionCommandHandoffView.swift`**

In `rowView(_:isHighlighted:)`:
```swift
                if pasteable {
                    Button("貼入") {
                        controller?.pasteCommandHandoffFromPanel(item)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .accessibilityIdentifier("handoff-paste-\(item.id)")
                }
```
Verify `commandHandoffPanel.statusMessage` banner (lines 317–324) remains visible above the footer, and simplify `footerActions` (gated by `if items.contains(where: { LmuxController.isCommandPasteable($0.handoff.kind) })`) to:
```swift
    private var footerActions: some View {
        HStack {
            Text("貼入為 Shell 草稿，按 Enter 才會送出")
                .font(.system(size: 11))
                .foregroundStyle(T.Colors.textSecondary.color)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
```

- [x] **Step 4: Build `lmux` debug target to verify compilation**

Run: `swift build --package-path App --product lmux`
Expected: `Build complete!` with 0 errors.

- [x] **Step 5: Commit Task 2**

```bash
git add App/Sources/LmuxUI/SessionCommandHandoffView.swift App/Sources/LmuxUI/SessionCommandDockView.swift
git commit -m "feat(command-dock): one-click paste for single handoff command and direct per-card paste"
```

---

### Task 3: E2E & Cross-Boundary Integration Tests (`SessionCommandDraftTests` + `SessionCommandDraftE2E`)

**Files:**
- Modify: `App/Sources/lmux-apptest/SessionCommandDraftTests.swift`
- Modify: `App/Sources/lmux-apptest/SessionCommandDraftE2E.swift`
- Modify: `beat/changes/fix-command-handoff-leaf-and-one-click/features/session-command-dock.feature` (add `# @covered-by: App/Sources/lmux-apptest/SessionCommandDraftTests.swift` and `# @covered-by: App/Sources/lmux-apptest/SessionCommandDraftE2E.swift` above `多筆待確認指令開啟清單並從卡片直接貼入`)

**Interfaces:**
- Consumes: `LmuxController.handleCommandDockButtonTap()`, `LmuxController.toggleCommandHandoffPopover()`, `LmuxController.pasteCommandHandoffFromPanel(_:)`, `LmuxController.isCommandHandoffPopoverShown`, `SessionCommandDockView.commandButton`, `TranscriptIndex` → `LmuxUI` incremental hook/refresh pipeline.
- Produces: Updated `@e2e` and cross-boundary integration tests covering all new/modified scenarios and edge cases.

- [x] **Step 1: Update `SessionCommandDraftTests.swift`, `SessionCommandDraftE2E.swift`, and `@covered-by` annotations**

1. Update header `// @scenario:` comments in `SessionCommandDraftTests.swift` and `SessionCommandDraftE2E.swift` to match the updated scenario name `單筆待確認指令點一次底部玻璃膠囊即貼回來源 session 並停在草稿` and add `// @scenario: 多筆待確認指令開啟清單並從卡片直接貼入`.
2. Add `# @covered-by:` lines above `多筆待確認指令開啟清單並從卡片直接貼入` in `beat/changes/fix-command-handoff-leaf-and-one-click/features/session-command-dock.feature`.
3. Update & add test assertions in `SessionCommandDraftTests.swift`:
   - **1-click single pasteable item**: with blank Claude input and 1 pasteable item, `controller.handleCommandDockButtonTap()` pastes `! <cmd>` into PTY stdin without Enter and keeps `isCommandHandoffPopoverShown == false`.
   - **1-click `.copyOnly` fallback**: with non-blank Claude input and 1 pasteable item, `controller.handleCommandDockButtonTap()` copies to clipboard, writes 0 bytes to PTY, opens popover (`isCommandHandoffPopoverShown == true`), and displays the copy-only `statusMessage`.
   - **Single `beatNext` item**: with 1 `beatNext` item alone, `controller.handleCommandDockButtonTap()` opens popover (`isCommandHandoffPopoverShown == true`), writes 0 bytes to PTY, and does not show a paste action.
   - **Mixed `1 pasteable + 1 beatNext`**: `controller.handleCommandDockButtonTap()` opens popover (`isCommandHandoffPopoverShown == true`) rather than 1-click pasting so Beat Handoff remains reachable.
   - **Multi-item direct per-card paste**: with 2 pasteable items, `controller.handleCommandDockButtonTap()` opens popover, and `controller.pasteCommandHandoffFromPanel(secondItem)` directly pastes the second command and closes popover without prior `selectCommandHandoffItem`.
   - **Keyboard `⌘⇧K` + `Enter`**: `controller.toggleCommandHandoffPopover()` opens popover with first pasteable item pre-selected (`selectedItemID == first.id`), and sending Return (`keyCode 36`) pastes it and closes popover.
   - **Cross-boundary incremental parallel tool-call test**: write lines 1–5 (with `last-prompt` at sibling `r1`) to the pane's transcript, refresh turns, then append lines 6–7 (`r2` + `a3` with ```` ```lmux-command ````), refresh turns + handoffs, and assert `renderedCommandHandoffItems` contains the command and `handleCommandDockButtonTap()` delivers it to PTY stdin.
4. Update `SessionCommandDraftE2E.swift` so its E2E assertions exercise the new 1-click dock tap and per-card `handoff-paste-<id>` button instead of the removed `"選取"` / `"貼入 Claude Code"` buttons.

- [x] **Step 2: Run full `Core` test suite and execute App E2E / integration verification**

1. Run `swift test --package-path Core` (all tests must pass).
2. Attempt `swift build --package-path App --product lmux-apptest` and run the session-command-dock test suites. (If the pre-existing unrelated `GpuIdle.swift:107` compile error on this branch blocks `lmux-apptest`, explicitly report it and verify `SessionCommandDraftTests` + cross-boundary incremental parallel tool-call + 1-click/multi-card/keyboard/mixed-item assertions via a compiled harness against `App/.build/out/Products/Debug/*.o` so every single assertion executes against the real compiled `LmuxUI` + `LmuxTranscript` binaries.)

- [x] **Step 3: Commit Task 3**

```bash
git add App/Sources/lmux-apptest/SessionCommandDraftTests.swift App/Sources/lmux-apptest/SessionCommandDraftE2E.swift beat/changes/fix-command-handoff-leaf-and-one-click/features/session-command-dock.feature
git commit -m "test(command-dock): update e2e and integration tests for one-click paste and parallel tool-call leaf"
```

---

### Task 4: Signed Release Build & Interactive UX Smoke Verification

**Files:**
- Build artifact: `App/build/lmux.app` (untracked build output)

**Interfaces:**
- Consumes: Completed Tasks 1–3
- Produces: Code-signed `App/build/lmux.app` verified with `codesign -d -r-`.

- [x] **Step 1: Build and sign `App/build/lmux.app`**

Run:
```bash
LMUX_CODESIGN_IDENTITY="lmux Local Code Signing" App/scripts/bundle.sh release
codesign -d -r- App/build/lmux.app
```
Expected: Build completes cleanly and `codesign -d -r-` outputs `certificate leaf = H"..."`.

- [ ] **Step 2: Interactive UX smoke-test checklist**

Verify on the built `App/build/lmux.app`:
1. Single pasteable command on blank Claude input → 1 click on dock `⌘` pastes `! <cmd>` without opening popover.
2. Single pasteable command with existing draft → 1 click copies to clipboard and opens popover with copy-only status banner.
3. Multiple commands → dock `⌘` opens popover; each pasteable card shows prominent `"貼入"` + `"複製"`, and clicking `"貼入"` pastes and closes.
4. `⌘⇧K` → opens popover with first pasteable command highlighted; `Enter` pastes and closes.
5. Beat Handoff–only turn → dock `⌘` opens popover showing `"複製"` only (no Shell-draft footer hint).
