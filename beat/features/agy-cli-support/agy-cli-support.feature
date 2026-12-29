# language: zh-TW
功能: 支援 Antigravity (`agy` CLI) 生命週期 Hook、狀態機與對話恢復

  使用者在 lmux 的 **終端機 tab** 中執行 **Antigravity** (`agy`) 時，
  lmux 透過 `~/.gemini/config/hooks.json` 的 `"lmux"` 群組旁聽生命週期事件，
  即時呈現執行中、待輸入、完成、失敗與中斷狀態，並在重啟時自動恢復對話，
  同時確保在非 lmux 環境（IDE、桌面版或其他終端機）下完全零干擾。

  作為 同時使用多個 AI CLI 的 lmux 使用者
  我想要 Antigravity (`agy`) 享有與 Claude Code、Codex 一致的 Hook 安裝、狀態追蹤、通知與重啟恢復
  這樣 我就能在同一個多工終端介面掌握所有 Agent 的進度與待確認提問

  @behavior @happy-path
  # @covered-by: Core/Tests/LmuxHooksTests/AgyInstallerTests.swift
  場景: 在既有 hooks.json 安裝與移除 Antigravity Hook 時保留其他設定
    假設 使用者的 `~/.gemini/config/hooks.json` 已包含其他自訂 Hook 群組
    當 lmux 規劃並安裝 **Antigravity** Hooks
    那麼 設定檔只新增頂層 `"lmux"` 群組，既有自訂群組維持原樣
    而且 工具類事件帶有萬用比對包裝，其餘生命週期事件為扁平處理器陣列
    而且 安裝狀態檢查回報已完整安裝，重複規劃不產生任何差異
    當 lmux 解除安裝 **Antigravity** Hooks
    那麼 設定檔逐字還原為安裝前的內容

  @behavior @edge-case
  # @covered-by: Core/Tests/LmuxHooksTests/AgyCliContractTests.swift
  # @covered-by: Core/Tests/LmuxHooksTests/AgyInstallerTests.swift
  場景: 在非 lmux 環境執行 Antigravity Hook 時快速輸出合法 JSON 並退出
    假設 **Antigravity** 的 `"lmux"` Hook 已安裝於全域設定檔
    而且 目前執行環境不在 lmux 的 **終端機 tab** 內
    當 **Antigravity** 觸發 `PreToolUse` 或 `Stop` 事件
    那麼 Hook 指令在純 Shell 路徑即輸出含 `decision` 的放行 JSON 並以成功碼結束
    當 **Antigravity** 觸發 `SessionStart`、`PreInvocation`、`PostInvocation` 或 `PostToolUse` 事件
    那麼 Hook 指令輸出空 JSON 物件並以成功碼結束

  @behavior @happy-path
  # @covered-by: Core/Tests/LmuxHooksTests/AgyStateTests.swift
  場景: Antigravity 多輪工具迴圈執行與正常結束的狀態轉換
    假設 一個 **終端機 tab** 正在執行 **Antigravity** 且目前為閒置狀態
    當 **Antigravity** 送出首輪模型呼叫前事件
    那麼 這個 **tab** 轉為進行中並累加一次 Turn 計數
    當 **Antigravity** 執行工具並接著送出同回合後續模型呼叫前事件
    那麼 這個 **tab** 維持進行中且不重複累加 Turn 計數，也不清空最近工具摘要
    當 **Antigravity** 送出正常結束事件
    那麼 這個 **tab** 轉為完成並發出一則完成通知

  @behavior @happy-path
  # @covered-by: Core/Tests/LmuxHooksTests/AgyStateTests.swift
  場景: Antigravity 提出問題或權限請求時顯示等待回應，作答後恢復進行中
    假設 一個 **終端機 tab** 正在執行 **Antigravity** 且目前為進行中
    當 **Antigravity** 呼叫向使用者提問的工具
    那麼 這個 **tab** 轉為**等待回應**（提問）狀態並觸發**等待回應**提醒
    當 該提問工具完成並回報結果
    那麼 這個 **tab** 恢復為進行中狀態

  @behavior @error-handling
  # @covered-by: Core/Tests/LmuxHooksTests/AgyStateTests.swift
  場景: Antigravity 因錯誤結束時顯示失敗，使用者中斷時靜默回到閒置
    假設 一個 **終端機 tab** 正在執行 **Antigravity** 且目前為進行中
    當 **Antigravity** 送出結束事件且終止原因為錯誤
    那麼 這個 **tab** 顯示為失敗狀態並發出失敗通知
    假設 另一個 **終端機 tab** 正在執行 **Antigravity** 且目前為進行中
    當 **Antigravity** 送出結束事件且終止原因為使用者取消
    那麼 這個 **tab** 靜默回到閒置狀態且不發出任何通知

  @behavior @happy-path
  # @covered-by: Core/Tests/LmuxHooksTests/AgyPayloadTests.swift
  場景: Antigravity 工具執行失敗時在執行記錄正確標記為失敗
    假設 一個 **終端機 tab** 正在執行 **Antigravity** 並開始執行一個終端指令工具
    當 該工具結束事件攜帶非空錯誤訊息
    那麼 **Agent 遙測** 的工具呼叫串流將該筆紀錄標記為失敗而非成功

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/Agy.swift
  場景: 重啟 lmux 時以安全旗標自動恢復 Antigravity 對話
    假設 一個 **終端機 tab** 以模型與權限模式旗標啟動 **Antigravity** 並綁定對話識別碼
    而且 啟動參數中同時夾帶一次性列印或含密鑰設定旗標
    當 lmux 儲存並於重啟後產生恢復指令
    那麼 恢復指令為 `agy` 搭配安全旗標與 `--resume <conversationId>`
    而且 一次性列印旗標與含密鑰的內聯設定不會出現在恢復指令中

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/Agy.swift
  場景: 在 lmux 介面與選單中以 Antigravity 身分管理 Hook 與顯示狀態
    假設 系統已安裝 `agy` 且尚未安裝 lmux 的 **Antigravity** Hooks
    當 使用者開啟 lmux 或從選單與設定頁管理 **Antigravity** Hooks
    那麼 使用者可以預覽 `~/.gemini/config/hooks.json` 差異並一鍵安裝或解除安裝
    而且 執行中的 **Antigravity** **終端機 tab** 在標題、關閉確認提示與 **右側 Inspector** 皆顯示為 Antigravity 而非 Claude Code
