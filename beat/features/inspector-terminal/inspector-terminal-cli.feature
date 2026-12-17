# language: zh-TW
功能: 讓同一個 workspace 的 CLI 與 agent 讀取並控制 Inspector 終端機

  在中央 **終端機 tab** 執行的程式（例如 Claude Code、Codex、**Antigravity**）可透過 `lmux inspector`
  查詢、開啟、讀取與操作同一個 **workspace** 的 **Inspector 終端機**，同時維持不搶焦點、密碼保護與
  跨 **workspace** 隔離。

  作為 在 lmux 中央終端機使用 AI agent 的使用者
  我想要 讓同一個 workspace 的 agent 能讀取右側終端機輸出並送出指令與中斷鍵
  這樣我就能 與 agent 共用右側終端機執行開發伺服器或測試，不必手動複製貼上 log

  背景:
    假設 目前的 **workspace** 已在中央開啟一個 **終端機 tab**

  @e2e @error-handling
  # @covered-by: App/Sources/lmux-apptest/InspectorTerminalControlTests.swift
  場景: 未授權的外部呼叫與未開啟狀態應回傳明確結果
    假設 外部輸入權限未開啟且目前的 **workspace** 尚未開啟 **Inspector 終端機**
    當 外部未帶驗證憑證的呼叫查詢 **Inspector 終端機** 狀態
    那麼 系統應拒絕該次查詢
    當 中央 **終端機 tab** 查詢 **Inspector 終端機** 狀態並嘗試讀取輸出或不自動開啟送出指令
    那麼 狀態查詢應回報尚未開啟
    而且 讀取與禁止自動開啟的送出操作皆應回報尚未開啟錯誤

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/InspectorTerminalControlTests.swift
  場景: 從中央終端機送出指令時自動開啟 Inspector 終端機、不搶焦點並可讀取輸出
    假設 **右側 Inspector** 目前處於收合狀態且鍵盤焦點位於中央 **終端機 tab**
    當 中央 **終端機 tab** 透過 `lmux inspector` 送出一段可辨識的指令
    那麼 **Inspector 終端機** 應自動啟動並展開 **右側 Inspector** 的「終端機」分頁
    而且 鍵盤焦點應維持在原本的中央 **終端機 tab**
    當 中央 **終端機 tab** 透過 `lmux inspector` 讀取輸出（行數模式、可視範圍模式與完整緩衝模式，單次回傳最多保留尾端 10,000 行與 1 MiB UTF-8）
    那麼 回傳的純文字內容應包含該指令的執行輸出

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/InspectorTerminalControlTests.swift
  場景: 透過控制鍵中斷 Inspector 終端機執行中的前景程式
    假設 目前 **workspace** 的 **Inspector 終端機** 正在執行一個持續等待的前景程式
    當 中央 **終端機 tab** 查詢 **Inspector 終端機** 狀態
    那麼 系統應回報該前景程式正在執行
    當 中央 **終端機 tab** 透過 `lmux inspector` 送出 Ctrl-C 控制鍵並接著送出新指令
    那麼 前景程式應被中斷且新指令的輸出可被讀取

  @e2e @error-handling
  # @covered-by: App/Sources/lmux-apptest/InspectorTerminalControlTests.swift
  場景: 密碼輸入期間拒絕讀取與送出到 Inspector 終端機
    假設 目前 **workspace** 的 **Inspector 終端機** 正處於密碼輸入保護狀態
    當 中央 **終端機 tab** 嘗試查詢狀態、讀取輸出與送出指令
    那麼 狀態應標示為密碼輸入保護狀態
    而且 讀取輸出與送出指令都應被拒絕

  @e2e @edge-case
  # @covered-by: App/Sources/lmux-apptest/InspectorTerminalControlTests.swift
  場景: 不同 workspace 的終端機互相隔離，背景 workspace 仍可讀取自己的輸出
    假設 第一個 **workspace** 的 **Inspector 終端機** 已有可辨識的輸出
    而且 使用者已建立並切換到第二個 **workspace**
    當 第二個 **workspace** 的中央 **終端機 tab** 嘗試查詢、讀取或指定第一個 **workspace** 的 **Inspector 終端機**
    那麼 系統應回報第二個 **workspace** 尚未開啟並拒絕跨 **workspace** 存取
    當 第一個 **workspace** 的中央 **終端機 tab** 讀取自己的 **Inspector 終端機** 輸出
    那麼 系統仍應正確回傳第一個 **workspace** 的輸出內容
