# language: zh-TW
功能: 從底部玻璃膠囊接續 Claude Code 的工作

  作為 使用 lmux 操作 Claude Code 的使用者
  我想要 從底部玻璃膠囊取用待確認指令、Inspector 終端機與 Session 文件
  這樣我就能 接續目前 workspace 的工作並在送出指令前核對內容

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/SessionCommandDockLayoutTests.swift
  場景: 暗色中央終端機顯示有材質層次的三圖示膠囊
    假設 lmux 使用暗色外觀且中央開啟終端機 tab
    那麼 中央畫布應呈現較通透的玻璃且沿終端機保留窄邊
    而且 終端機底色應比中央畫布厚且文字清楚
    而且 底部玻璃膠囊應懸浮置中於終端機頁面底部上方
    而且 三個入口應為指令、終端機與文件圖示
    而且 既有底部狀態列仍顯示原有資訊與控制

  @e2e @edge-case
  # @covered-by: App/Sources/lmux-apptest/SessionCommandDockLayoutTests.swift
  場景: 減少透明度與縮窄視窗仍可操作
    假設 使用者開啟減少透明度
    當 使用者縮窄暗色 lmux 視窗
    那麼 底部玻璃膠囊與終端機應使用可閱讀的實底
    而且 膠囊與底部狀態列及既有控制不重疊
    而且 三個圖示可用鍵盤操作且有功能名稱

  @behavior @happy-path
  # @covered-by: Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift
  場景: 從同一份助理回覆辨識正式交接與舊式候選
    假設 Claude Code 回覆包含完整的 lmux-command 區塊
    而且 回覆也用「你自己輸入」搭配反引號交接另一條完整指令
    那麼 待確認指令應包含完整區塊中的原始內容
    而且 另一條指令應列為指令候選並可查看原文

  @behavior @edge-case
  # @covered-by: Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift
  場景: 不把串流殘段、範例和執行回報當成待確認指令
    假設 Claude Code 回覆包含未閉合的 lmux-command 區塊
    而且 回覆中另有教學範例、計畫中的工具操作及已執行指令
    那麼 這些文字應略過

  @behavior @edge-case
  # @covered-by: Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift
  場景: 平行工具呼叫造成對話鏈分岔時仍辨識最終回覆中的待確認指令
    假設 Claude Code 在同一回合觸發平行工具呼叫，且非明確的最後提示指標停在較早的兄弟工具結果
    而且 該回合後續從另一條兄弟分支繼續並產生包含完整 lmux-command 區塊的最終助理回覆
    那麼 待確認指令應包含最終助理回覆中的原始指令內容

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/SessionCommandDraftTests.swift
  場景: 從 Beat Handoff 複製完整的下一步指令
    假設 目前 Claude Code 回覆的 Beat Handoff 摘要有下一步指令
    當 使用者在待確認指令清單複製該下一步指令
    那麼 剪貼簿應包含完整的 Beat 斜線指令與所有參數
    而且 目前終端機輸入應維持原樣

  @behavior @happy-path
  # @covered-by: Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift
  場景: 辨識 Beat Handoff 中的下一步指令
    假設 完整 Claude Code 回覆包含下列 Beat Handoff 摘要
      """
      ## Beat Handoff
      change: 2026-12-03-capacity-busy   phase: implement   preset: full
      next: /beat:apply 2026-12-03-capacity-busy fix-from-verify
      blocked-on: none (open: F1, F2, F7); archive 要等 Task 13a/13b 完成
      """
    那麼 Beat Handoff 的下一步應為「/beat:apply 2026-12-03-capacity-busy fix-from-verify」

  @behavior @edge-case
  # @covered-by: Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift
  場景: 略過區塊外或內容有歧義的下一步欄位
    假設 Claude Code 回覆包含區塊外、無指令值或重複的下一步欄位
    那麼 這些欄位不應出現在待確認指令清單

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/SessionCommandDraftTests.swift
  # @covered-by: App/Sources/lmux-apptest/SessionCommandDraftE2E.swift
  場景: 單筆待確認指令點一次底部玻璃膠囊即貼回來源 session 並停在草稿
    假設 目前 **終端機 tab** 顯示該 Claude Code session 的空白輸入框
    而且 **底部玻璃膠囊** 有一筆可貼入的待確認指令
    當 使用者點擊 **底部玻璃膠囊** 的指令圖示一次
    那麼 不應額外開啟選取面板，輸入框應直接顯示帶有單一 Shell 模式前綴的可編輯草稿
    而且 指令在使用者按 Enter 之前不會執行

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/SessionCommandDraftTests.swift
  場景: 多筆待確認指令開啟清單並從卡片直接貼入
    假設 目前 **終端機 tab** 顯示該 Claude Code session 的空白輸入框
    而且 **底部玻璃膠囊** 有多筆可貼入的待確認指令
    當 使用者點擊 **底部玻璃膠囊** 的指令圖示並點擊目標指令卡片的貼入按鈕
    那麼 輸入框應顯示該指令帶有單一 Shell 模式前綴的可編輯草稿並關閉清單
    而且 指令在使用者按 Enter 之前不會執行

  @e2e @edge-case
  # @covered-by: App/Sources/lmux-apptest/SessionCommandDraftTests.swift
  場景: 保留既有草稿或輸入狀態無法確認時提供複製
    假設 來源 Claude Code 的輸入框已有草稿或無法確認可貼入
    當 使用者查看待確認指令
    那麼 使用者應可複製完整指令
    而且 原有輸入及其他終端機 tab 不會收到貼入內容

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/SessionCommandDockInspectorTests.swift
  場景: 用中間圖示切換 Inspector 終端機
    當 使用者按下底部玻璃膠囊的終端機圖示
    那麼 右側 Inspector 應顯示終端機分頁並直接啟動終端機 shell
    當 使用者收起再開啟
    那麼 原 workspace 的 Inspector 終端機仍可接續原本的工作

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/SessionCommandDockInspectorTests.swift
  場景: 從 Session 文件開啟右側即時預覽
    假設 當前終端機 tab 的 session 已新建或修改 Markdown 與 HTML 文件
    當 使用者按下底部玻璃膠囊的文件圖示
    那麼 右側 Inspector 應列出當前 Session 文件
    當 使用者點選一個檔名
    那麼 右側 Inspector 應切到即時預覽並顯示該文件
