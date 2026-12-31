# language: zh-TW
功能: 從右側 Inspector 使用可收合的終端機

  **右側 Inspector** 提供可互動的 **Inspector 終端機**。收起面板時，中央區域取回右側所占的寬度，右側 shell 仍可繼續執行。
  從中央終端機開啟右側即時預覽後，使用者可切回「終端機」分頁接續原本的工作。

  作為 需要同時使用兩個終端機的 lmux 使用者
  我想要 在右側開啟第二個終端機，並在需要閱讀長路徑時快速收合
  這樣我就能 直接從中央終端機開啟檔案預覽，稍後也能接續右側的工作

  背景:
    假設 目前的 **workspace** 已在中央開啟一個 **終端機 tab**

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/InspectorTerminalInteractionTests.swift
  場景: 從目前中央終端機的工作目錄開啟右側 shell
    假設 中央的 **終端機 tab** 已切換到目前 **workspace** 下的另一個資料夾
    當 使用者在 **右側 Inspector** 的「終端機」分頁選擇「開啟終端機」
    那麼 **Inspector 終端機** 的 shell 應從中央終端機目前所在的資料夾開始
    而且 使用者可以立即在右側輸入指令
    而且 中央仍只顯示原本的終端機

  @e2e @edge-case
  # @covered-by: App/Sources/lmux-apptest/InspectorTerminalInteractionTests.swift
  場景: 中央終端機未回報目錄時從 workspace 的工作目錄開始
    假設 中央的 **終端機 tab** 未提供目前的工作目錄
    當 使用者在 **右側 Inspector** 的「終端機」分頁選擇「開啟終端機」
    那麼 **Inspector 終端機** 的 shell 應從 **workspace** 的工作目錄開始

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/InspectorTerminalFocusTests.swift
  場景: 由右側終端機收合後，鍵盤回到中央且右側指令繼續執行
    假設 **Inspector 終端機** 已輸出一段文字並正在執行會繼續輸出的指令
    當 使用者在右側持有鍵盤焦點時按下 ⌥⌘B
    那麼 **右側 Inspector** 應收起
    而且 中央的 **終端機 tab** 應取回右側所占的寬度並接收鍵盤輸入
    當 使用者再次按下 ⌥⌘B
    那麼 **右側 Inspector** 應顯示原本的「終端機」分頁
    而且 右側應顯示收起前的輸出以及收合期間產生的新輸出

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/InspectorTerminalPreviewTests.swift
  場景: 收合後可點擊中央已印出的折行路徑並在右側預覽
    假設 **Inspector 終端機** 已有一段可辨識的輸出
    而且 中央的 **終端機 tab** 已印出 **可預覽檔案** 的路徑
    而且 該路徑在 **右側 Inspector** 展開時因寬度不足而折行
    而且 中央區域在 Inspector 收起時足以容納完整路徑
    當 使用者收起 Inspector
    那麼 已印出的路徑應顯示在同一行
    當 使用者 ⌘-click 該路徑並在 **開啟選單** 選擇「在右側欄即時預覽」
    那麼 Inspector 應重新展開並預覽該檔案
    當 使用者切回「終端機」分頁
    那麼 應可接續原本的 shell 並查看原本的輸出

  @e2e @edge-case
  # @covered-by: App/Sources/lmux-apptest/InspectorTerminalInteractionTests.swift
  場景: 切換 workspace 時各自保留右側 shell
    假設 **workspace** A 的 **Inspector 終端機** 已輸出可識別的文字
    當 使用者切到尚未開過右側終端機的 workspace B 並選擇「終端機」分頁
    那麼 B 應顯示「開啟終端機」的入口
    當 使用者為 B 開啟終端機後切回 A 的「終端機」分頁
    那麼 A 應顯示原本的 shell 與輸出

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/InspectorTerminalInteractionTests.swift
  場景: 明確關閉右側終端機後可以開啟新的 shell
    假設 **Inspector 終端機** 已輸出可識別的文字
    當 使用者在 **右側 Inspector** 完成「關閉終端機」操作
    那麼 右側應顯示「開啟終端機」的入口
    當 使用者再開啟終端機
    那麼 右側應顯示新的 shell，先前的輸出應從畫面清除
