# Tasks: claude-shell-mode-status

## Quality Principles

**Testing:** Tests verify behavior (return values, state changes, responses), not wiring.
If the main assertion is `toHaveBeenCalledWith`, rewrite to assert on the function's output.

**Code:** No single new file exceeds ~300 lines. If it grows past that, split into focused sub-modules.

### Task 1: Core 狀態轉換與單元測試

- [x] 在 `Core/Sources/LmuxHooks/AgentState.swift` 新增 `PaneAgent.claudeShellCommandFinished(focused:)`，於 `.running` 時切為 `.done` 並產生完成通知（聚焦時抑制系統通知，非 `.running` 時回傳 `nil`）。
- [x] 在 `Core/Tests/LmuxHooksTests/AgentStateTests.swift` 新增對應 3 個 `@scenario` 標註的單元測試，驗證未聚焦通知、聚焦抑制通知與重複結束冪等性。
- [x] 驗證：`swift test --package-path Core --filter AgentStateTests`

### Task 2: 獨立 PGID shell 子行程偵測

- [x] 在 `App/Sources/LmuxUI/MessageActions.swift` 新增 `ClaudeProcess.detachedShellChild(of:)`，以 `proc_listpids(PROC_PPID_ONLY, ...)` 與 `proc_pidinfo(PROC_PIDT_SHORTBSDINFO)` 過濾獨立 process group 且為非 `login` shell 的存活直屬子行程。
- [x] 在 `App/Sources/LmuxUI/Model.swift` 的 `Pane` 新增 `claudeShellPID` 與 `claudeShellWatch`。

### Task 3: 串接輸入後探測、kqueue 監聽與清理

- [x] 在 `App/Sources/LmuxUI/Agent.swift` 的 `checkClaudeWorkingAfterInput(_:)` 優先檢查 `ClaudeProcess.detachedShellChild(of:)`，命中時切入 `.running` 並掛上 `DispatchSource.makeProcessSource(.exit)`。
- [x] 在 `Agent.swift` 實作 `claudeShellChildExited` 與 `clearClaudeShellWatch`，並在正式 Claude 主回合 Hook、OSC 7501 狀態回報、中斷、重設時取消監聽。
- [x] 在 `App/Sources/LmuxUI/Controller.swift` 關閉 tab 清理流程中取消並釋放 `claudeShellWatch` / `claudeShellPID`。
- [x] 驗證：`scripts/test-local.sh --quick`
