# Proposal: Claude Code 本地 shell 指令狀態追蹤

## Why

使用者在 Claude Code 的 **終端機 tab** 中執行 **本地 shell 指令**（例如 `! git push`、`! pytest`）時，Claude Code 不會送出 `UserPromptSubmit`、`PreToolUse`、`Stop` Hook，也不會送出 **OSC 7501 狀態回報**。既有畫面偵測只檢查 `esc to interrupt`，無法辨識顯示 `(ctrl+b to run in background)` 的本地 shell 執行畫面。這會導致長耗時指令在執行期間，sidebar 仍停留在原本的 **完成** 或 **閒置** 狀態，且指令結束後也沒有完成通知。

## What Changes

- 在輸入後檢查流程中，新增針對 Claude Code 獨立 process group 的 shell 子行程偵測，排除與 Claude Code 同 group 的 MCP server 與 `caffeinate`。
- 偵測到 **本地 shell 指令** 子行程時，將該 **終端機 tab** 切為 **進行中**，並以 `kqueue`（`DispatchSource.makeProcessSource(.exit)`）監聽該子行程結束。
- 子行程結束且期間未被新的正式回合接管時，將狀態轉為 **完成**；若該 tab 非 **focused tab**，比照一般回合發送完成通知與未讀提示。
- 若期間收到新的 Claude 主回合 Hook、**OSC 7501 狀態回報**、中斷或重設，立即取消 shell 監聽並由正式回合接手。

## Impact

- 影響檔案：
  - `Core/Sources/LmuxHooks/AgentState.swift`
  - `Core/Tests/LmuxHooksTests/AgentStateTests.swift`
  - `App/Sources/LmuxUI/MessageActions.swift`
  - `App/Sources/LmuxUI/Agent.swift`
  - `App/Sources/LmuxUI/Model.swift`
  - `App/Sources/LmuxUI/Controller.swift`
- 不影響 Codex、Antigravity 或一般 shell tab。
- 不增加背景常駐輪詢（僅在輸入 Enter 後短暫探測，偵測後改為事件驅動 `kqueue` 監聽）。
