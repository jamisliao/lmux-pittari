# Design: Claude Code 本地 shell 指令狀態追蹤

## Approach

在既有的輸入後狀態探測（`checkClaudeWorkingAfterInput`）中，於畫面字串檢查前先探測 Claude Code 行程是否啟動了獨立 process group 的 shell 子行程。偵測成功後將 `PaneAgent` 切入 `.running` 並掛上 `kqueue`（`DispatchSource.makeProcessSource(.exit)`）等待該子行程退出；退出時若未由正式回合接手，呼叫 `PaneAgent.claudeShellCommandFinished(focused:)` 轉為 `.done` 並經既有 `apply(_:to:focused:)` 路徑更新未讀、通知 bar 與系統通知。

## Key Decisions

1. **以獨立 process group（`pgid != parentGroup`）過濾 shell 子行程**
   - 實機觀察確認：Claude Code 閒置時即有 MCP server（`node`、`npm exec`）與 `caffeinate` 子行程，但皆與 `claude` 共用同一個 `pgid`；唯有 `!` 本地 shell 指令會由 Claude Code 以獨立 `pgid` 啟動 `/bin/zsh -c ...`（或其他 shell）。
   - 使用 `proc_listpids(PROC_PPID_ONLY, ...)` 與 `proc_pidinfo(PROC_PIDT_SHORTBSDINFO)` 過濾活著、非 `login`、名稱屬於 `ClaudeProcess.shells` 且 `pgid != parentGroup` 的直屬子行程，避免誤判 MCP server 與短命 hook。
   - ADR 評估：不需獨立 ADR（局部實作策略，可隨時調整且不改變跨模組契約）。

2. **事件驅動結束偵測，不增加背景輪詢**
   - 僅於 `onReturnKey` 觸發既有 `[100, 200, 400]` ms 探測；命中後改以 `DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)` 等待退出，並於 `resume()` 後立刻檢查 `ClaudeProcess.alive(pid)` 防範快速退出競態。
   - 任一正式 Claude 主回合 Hook（`UserPromptSubmit`、`PreToolUse`、`Stop`、`StopFailure`、`SessionStart`、`SessionEnd`、`Interrupt`）、OSC 7501 狀態回報、使用者中斷、重設或關閉 tab 時，立即取消監聽器並清掉 `claudeShellPID`，避免舊 shell 退出覆蓋正在進行的正式回合。

3. **結束時比照一般回合切為 `.done` 並發通知**
   - 呼叫 `PaneAgent.claudeShellCommandFinished(focused:)` 產生 `AgentAlert.done(lastMessage: nil)`；未聚焦時由 `apply(_:to:focused:)` 記錄未讀與發送通知，聚焦時抑制系統通知。

## Components

| 檔案 | 職責 |
|---|---|
| `Core/Sources/LmuxHooks/AgentState.swift` | 新增 `PaneAgent.claudeShellCommandFinished(focused:)` 狀態轉換 |
| `Core/Tests/LmuxHooksTests/AgentStateTests.swift` | 驗證 `.done`/`.idle` → `.running` → `.done` 與聚焦／未聚焦通知及冪等性 |
| `App/Sources/LmuxUI/MessageActions.swift` | 新增 `ClaudeProcess.detachedShellChild(of:)` 獨立 PGID shell 子行程探測 |
| `App/Sources/LmuxUI/Model.swift` | `Pane` 新增 `claudeShellPID` 與 `claudeShellWatch` |
| `App/Sources/LmuxUI/Agent.swift` | 串接 `checkClaudeWorkingAfterInput`、`claudeStartedShellCommand`、`watchClaudeShellChild`、`claudeShellChildExited` 與 `clearClaudeShellWatch` |
| `App/Sources/LmuxUI/Controller.swift` | 關閉 tab 時取消並清理 `claudeShellWatch` / `claudeShellPID` |
