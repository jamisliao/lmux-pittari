# language: zh-TW
功能: 追蹤 Claude Code 本地 shell 指令的執行狀態

  使用者在 Claude Code 執行 **本地 shell 指令** 時不會觸發 Hook 或 **OSC 7501 狀態回報**。
  lmux 透過偵測 Claude Code 獨立 process group 的 shell 子行程，讓 sidebar 準確反映執行與完成狀態。

  作為 在 lmux 使用 Claude Code 的開發者
  我想要 執行 **本地 shell 指令** 時看到 tab 切換為 **進行中**，並在結束後切換為 **完成**
  這樣 我能即時掌握耗時指令的進度並在切換到其他工作時收到通知

  @behavior @happy-path
  # @covered-by: Core/Tests/LmuxHooksTests/AgentStateTests.swift
  場景: 未聚焦的 tab 執行本地 shell 指令完成後顯示完成並發送通知
    假設 一個 Claude Code 的 **終端機 tab** 目前狀態為 **完成**
    當 使用者送出 **本地 shell 指令** 且該指令開始執行
    那麼 **終端機 tab** 的狀態切換為 **進行中**
    當 該 **本地 shell 指令** 結束且該 tab 不是 **focused tab**
    那麼 **終端機 tab** 的狀態切換為 **完成**
    而且 lmux 發送一次完成通知

  @behavior @happy-path
  # @covered-by: Core/Tests/LmuxHooksTests/AgentStateTests.swift
  場景: 聚焦中的 tab 執行本地 shell 指令完成後顯示完成但不重複跳通知
    假設 一個 Claude Code 的 **終端機 tab** 目前狀態為 **閒置**
    當 使用者送出 **本地 shell 指令** 且該指令開始執行
    那麼 **終端機 tab** 的狀態切換為 **進行中**
    當 該 **本地 shell 指令** 結束且該 tab 是 **focused tab**
    那麼 **終端機 tab** 的狀態切換為 **完成**
    而且 lmux 不會彈出系統通知

  @behavior @edge-case
  # @covered-by: Core/Tests/LmuxHooksTests/AgentStateTests.swift
  場景: 本地 shell 指令結束後重複收到結束訊號不會重複轉換狀態
    假設 一個 Claude Code 的 **終端機 tab** 的 **本地 shell 指令** 已結束並轉為 **完成**
    當 系統再次收到同一指令的結束事件
    那麼 **終端機 tab** 維持 **完成**
    而且 不會產生額外通知
