---
change: claude-shell-mode-status
date: 2026-12-15
sha: 2378523
mode: incremental
round: 2
base: 55e75b7
findings:
  - { id: F1, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:803", fix: "將 DispatchSourceProcess 存活檢查移入 setRegistrationHandler 並使用 ClaudeProcess.isLive(_:) 排除僵屍行程，避免非同步註冊競態導致 tab 卡在進行中。", status: fixed }
  - { id: F2, severity: WARNING, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:961", fix: "在 clearStatus(_:) 入口呼叫 clearClaudeShellWatch(pane)，手動清除狀態時立即取消本地 shell 監聽。", status: fixed, reach: reachable }
  - { id: F3, severity: WARNING, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:760", fix: "核准權限路徑傳入 detectLocalShell: false、優先檢查 screenWorking 再探測 detachedShellChild，並於 PostToolUse / PostToolUseFailure / PermissionRequest 取消 shell 監聽。", status: fixed, reach: reachable }
  - { id: F4, severity: WARNING, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1391", fix: "在 otherProgramStatus 的 OSC 7501 .clear 分支與 deferNativeCompletion 之前為 Claude 呼叫 clearClaudeShellWatch(pane)。", status: fixed, reach: reachable }
  - { id: F5, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:771", fix: "進入 checkClaudeWorkingAfterInput 時先快照既有 detachedShellChildren(of: pid)，避免重複掛載已背景化（ctrl+b）的舊本地 shell 子行程。", status: fixed, reach: reachable }
  - { id: F6, severity: SUGGESTION, dimension: 5A, scenario: "", file: "beat/changes/archive/2026-12-15-claude-shell-mode-status/proposal.md:23", fix: "改用 GLOSSARY.md 標準術語「一般終端機 tab」。", status: fixed, reach: speculative }
  - { id: F7, severity: SUGGESTION, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Controller.swift:896", fix: "於 Controller.discard(_:) 改呼叫 clearClaudeShellWatch(pane) 消除重複清理程式碼。", status: fixed, reach: reachable }
  - { id: F8, severity: SUGGESTION, dimension: 1B, scenario: "", file: "App/Sources/LmuxUI/MessageActions.swift:313", fix: "未來可補上 detachedShellChild 與 kqueue 取消生命週期的整合測試。", status: open, reach: reachable }
---

# Verification Report: `claude-shell-mode-status` (Round 2, Incremental)

- **Range:** `55e75b7..2378523` (Round 1 full: `220a41a..55e75b7`)
- **Result:** `passed` — 0 open CRITICAL, 0 open WARNING, 1 open SUGGESTION (`F8`)

## Dimension Summary

- **Dimension 1 (Gherkin coverage & test quality):** PASS — 3/3 scenarios in `claude-shell-mode-status.feature` covered by behavioral tests in `Core/Tests/LmuxHooksTests/AgentStateTests.swift`.
- **Dimension 2 (Proposal alignment):** PASS — All goals in `proposal.md` implemented and scoped to Claude Code panes.
- **Dimension 3 (Design adherence):** PASS — `F2`, `F3`, `F4` verified fixed in Round 2.
- **Dimension 4 (Code quality):** PASS — `F1` (CRITICAL), `F3`, `F4`, `F5`, `F7` verified fixed in Round 2; no new CRITICAL or WARNING.
- **Dimension 5 (Living docs sync):** PASS — `GLOSSARY.md` updated with `**本地 shell 指令**`; `F6` fixed.

## Automated Tests (`scripts/test-local.sh --quick` @ `2378523`)

- `core`: PASS (20s)
- `hook-latency`: PASS (3s)
- `bundle`: PASS (393s)
- `apptest` (`--quick`): PASS (2133s)
- `imetest`: PASS (574s)
