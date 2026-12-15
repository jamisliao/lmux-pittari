# language: zh-TW
功能: lmux 顯示 CLI 主動回報的 agent 狀態

  支援 OSC 7501 的程式能查詢終端機能力並回報狀態。
  Claude Code 和 Antigravity 的回報與既有 hook 一起維護同一個 tab 的狀態。

  作為 在 lmux 同時使用多個 CLI 的使用者
  我想要 sidebar 使用各 CLI 主動回報的狀態
  這樣 我能及時知道哪一個 tab 正在執行或需要我回應

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/Agents.swift
  場景: 終端機回覆能力查詢
    假設 程式在一個 **終端機 tab** 執行
    當 該程式送出 **OSC 7501 能力查詢**
    那麼 該程式收到支援回覆
    而且 其他 tab 不會收到該回覆

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/E2ERunning.swift
  場景: Claude 回報開始執行沒有開始 hook 的指令
    假設 Claude Code 已成功協商 OSC 7501
    當 Claude Code 開始執行直接輸入的 shell 指令或剛核准的 Bash 指令並送出 **OSC 7501 狀態回報**
    那麼 **終端機 tab** 在指令結束前顯示 **進行中**

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/NativeProgram.test.swift
  場景: Antigravity 回報正在等待使用者
    假設 **Antigravity** 使用預設 OSC 7501 設定
    當 **Antigravity** 查詢成功並回報需要使用者核准
    那麼 **終端機 tab** 顯示 **等待回應**
    當 使用者核准且該程式回報開始執行
    那麼 **終端機 tab** 顯示 **進行中**

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/NativeProgram.test.swift
  場景: hook 和回報描述同一次狀態轉換
    假設 **終端機 tab** 的 CLI 同時送出 hook 與 **OSC 7501 狀態回報**
    當 兩者以任一順序描述同一次 **等待回應** 或 **完成**
    那麼 lmux 只新增一筆對應通知
    而且 可唯一配對的回合細節會補入原本的通知

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/NativeProgram.test.swift
  場景: 前一次核准的晚到 hook 不會改寫下一次等待
    假設 Claude Code 在同一回合先後以 OSC 回報兩次等待核准
    而且 使用者已回應第一次核准並讓 Claude Code 繼續工作
    當 第一次核准的 hook 在第二次等待開始後才抵達
    那麼 兩次等待各有一筆通知
    而且 第二筆通知仍顯示原本的訊息

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/NativeProgram.test.swift
  場景: 未回報進行中仍可辨認第二次核准
    假設 Claude Code 已就第一個核准請求回報 **等待回應**
    而且 hook 已提供第一個請求的識別
    當 使用者核准第一個請求後，Claude Code 直接回報下一次 **等待回應**
    而且 hook 確認這是同一回合中的另一個核准請求
    那麼 兩次等待各有一筆通知

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/NativeProgram.test.swift
  場景: 重送同一次等待不會新增通知
    假設 Claude Code 已就一個核准請求回報 **等待回應** 並產生通知
    當 使用者按鍵後 Claude Code 重送該次 **等待回應**
    那麼 該 **終端機 tab** 仍顯示 **等待回應**
    而且 通知仍只有原本的一筆

  @behavior @happy-path
  # @covered-by: App/Sources/lmux-apptest/NativeProgram.test.swift
  場景: OSC 狀態與通知可在未安裝 hook 時運作
    假設 一個未安裝 hook 的 CLI 已成功協商 OSC 7501
    當 該 CLI 回報進行中
    那麼 該 tab 顯示進行中
    當 該 CLI 回報等待回應或完成
    那麼 lmux 顯示對應狀態並新增一筆基本通知

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/NativeProgram.test.swift
  場景: 兩種完成事件順序都只顯示本回合的待確認指令一次
    假設 Claude Code 當前回合的回覆包含一筆 **待確認指令** 和一筆 **Beat Handoff** 的下一步指令
    當 該回合的主回合 Stop hook 與 OSC 完成回報以任一順序抵達
    而且 使用者查看 **待確認指令**
    那麼 清單只顯示當前回合的兩筆指令，每筆各一次

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/NativeProgram.test.swift
  場景: 回合完成後的閒置回報保留結果
    假設 **終端機 tab** 的最新回合已顯示 **完成**
    當 同一程式回到提示列並回報 **閒置**
    那麼 原本的完成結果仍可查看

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/NativeProgram.test.swift
  場景: Claude 主回合完成後仍有背景子 agent
    假設 Claude Code 的 hook 表示有 **背景子 agent** 還在執行
    而且 主回合的回覆包含一筆 **待確認指令**
    當 Claude Code 送出主回合的完成狀態與 Stop hook
    那麼 **終端機 tab** 仍顯示 **進行中**
    而且 lmux 尚未發出完成通知，**待確認指令** 清單也尚未顯示這筆指令
    當 最後一個背景子 agent 結束
    那麼 lmux 發出一筆完成通知
    而且 **待確認指令** 清單只顯示該回合的指令一次

  @behavior @error-handling
  # @covered-by: App/Sources/lmux-apptest/NativeProgram.test.swift
  場景: 其他程式無法借用 agent 身分回報
    假設 agent 已離開 **終端機 tab** 的前景
    當 接手前景的其他程式使用該 agent 的身分送出 **OSC 7501 狀態回報**
    那麼 該回報不會改變 agent 的狀態

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/NativeProgram.test.swift
  場景: agent 離開後清除進行中的狀態
    假設 CLI 的 **OSC 7501 狀態回報** 讓 **終端機 tab** 顯示 **進行中**
    當 該程式離開且 shell 取回前景
    那麼 **終端機 tab** 回到 **閒置**
    而且 lmux 不會新增完成通知

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/NativeProgram.test.swift
  場景: 同名 agent 接手後忽略上一個執行的完成回報
    假設 舊 agent 的完成回報已進入處理佇列
    當 同名的新 agent 接手同一個 tab 並回報進行中後才處理該舊回報
    那麼 該 tab 繼續顯示新 agent 進行中
    而且 舊回報不會新增完成通知

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/NativeProgram.test.swift
  場景: 前景更替期間歸屬不明的完成回報不會套用
    假設 舊 agent 退出時仍有未解析的終端機輸出
    當 同名的新 agent 在解析該輸出前接手同一個 **終端機 tab**
    而且 lmux 無法確認輸出中的完成回報屬於哪次執行
    那麼 該回報不會把新 agent 標成 **完成** 或新增通知
    當 新 agent 送出可歸屬於該次執行的進行中回報
    那麼 該 tab 顯示 **進行中**

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/NativeProgram.test.swift
  場景: agent 在退出前送出的結尾回報仍可完成回合
    假設 lmux 在 agent 退出前已將完成回報歸屬於該次執行
    當 shell 取回前景且沒有後續工作接手時處理該回報
    那麼 該回合顯示完成並只新增一筆完成通知

  @e2e @edge-case
  # @covered-by: App/Sources/lmux-apptest/E2ERunning.swift
  場景: 停用終端機標題時仍能看到 Claude 執行指令
    假設 Claude Code 停用終端機標題且沒有送出 **OSC 7501 狀態回報**
    當 使用者送出直接 shell 指令或核准 Bash 指令
    那麼 **終端機 tab** 仍會根據既有的 hook 與畫面提示顯示 **進行中**

  @e2e @edge-case
  # @covered-by: App/Sources/lmux-apptest/NativeProgram.test.swift
  場景: Codex 直接回報狀態
    假設 Codex CLI 未送出 **OSC 7501 能力查詢**
    當 Codex CLI 直接回報正在工作
    那麼 **終端機 tab** 顯示 **進行中**
