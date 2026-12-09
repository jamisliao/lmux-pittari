# language: zh-TW
功能: lmux 顯示 CLI 主動回報的 agent 狀態

  支援 OSC 7501 的程式能查詢終端機能力並回報狀態。
  Claude Code 和 Antigravity 的回報與既有 hook 一起維護同一個 tab 的狀態。

  作為 在 lmux 同時使用多個 CLI 的使用者
  我想要 sidebar 使用各 CLI 主動回報的狀態
  這樣 我能及時知道哪一個 tab 正在執行或需要我回應

  @e2e @happy-path
  場景: 終端機回覆能力查詢
    假設 程式在一個 **終端機 tab** 執行
    當 該程式送出 **OSC 7501 能力查詢**
    那麼 該程式收到支援回覆
    而且 其他 tab 不會收到該回覆

  @e2e @happy-path
  場景: Claude 回報開始執行沒有開始 hook 的指令
    假設 Claude Code 已成功協商 OSC 7501
    當 Claude Code 開始執行直接輸入的 shell 指令或剛核准的 Bash 指令並送出 **OSC 7501 狀態回報**
    那麼 **終端機 tab** 在指令結束前顯示 **進行中**

  @e2e @happy-path
  場景: Antigravity 回報正在等待使用者
    假設 **Antigravity** 使用預設 OSC 7501 設定
    當 **Antigravity** 查詢成功並回報需要使用者核准
    那麼 **終端機 tab** 顯示 **等待回應**
    當 使用者核准且該程式回報開始執行
    那麼 **終端機 tab** 顯示 **進行中**

  @behavior @edge-case
  場景: hook 和回報描述同一次狀態轉換
    假設 **終端機 tab** 的 CLI 同時送出 hook 與 **OSC 7501 狀態回報**
    當 兩者以任一順序描述同一次 **等待回應** 或 **完成**
    那麼 lmux 只新增一筆對應通知
    而且 之後收到的相關回合細節可以補入該通知

  @behavior @edge-case
  場景: 回合完成後的閒置回報保留結果
    假設 **終端機 tab** 的最新回合已顯示 **完成**
    當 同一程式回到提示列並回報 **閒置**
    那麼 原本的完成結果仍可查看

  @behavior @edge-case
  場景: Claude 主回合完成後仍有背景子 agent
    假設 Claude Code 的 hook 表示有 **背景子 agent** 還在執行
    當 Claude Code 送出主回合的完成狀態
    那麼 **終端機 tab** 仍顯示 **進行中**
    而且 lmux 等背景工作都結束後才發出完成通知

  @behavior @error-handling
  場景: 其他程式無法借用 agent 身分回報
    假設 agent 已離開 **終端機 tab** 的前景
    當 接手前景的其他程式使用該 agent 的身分送出 **OSC 7501 狀態回報**
    那麼 該回報不會改變 agent 的狀態

  @behavior @edge-case
  場景: agent 離開後清除進行中的狀態
    假設 CLI 的 **OSC 7501 狀態回報** 讓 **終端機 tab** 顯示 **進行中**
    當 該程式離開且 shell 取回前景
    那麼 **終端機 tab** 回到 **閒置**
    而且 lmux 不會新增完成通知

  @e2e @edge-case
  場景: 停用終端機標題時仍能看到 Claude 執行指令
    假設 Claude Code 停用終端機標題且沒有送出 **OSC 7501 狀態回報**
    當 使用者送出直接 shell 指令或核准 Bash 指令
    那麼 **終端機 tab** 仍會根據既有的 hook 與畫面提示顯示 **進行中**

  @e2e @edge-case
  場景: Codex 直接回報狀態
    假設 Codex CLI 未送出 **OSC 7501 能力查詢**
    當 Codex CLI 直接回報正在工作
    那麼 **終端機 tab** 顯示 **進行中**
