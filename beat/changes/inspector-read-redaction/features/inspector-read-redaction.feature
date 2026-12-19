# language: zh-TW
功能: 讀取 Inspector 終端機輸出時預設執行本機雙層脫敏

  當中央 **終端機 tab** 的程式或 AI agent 透過 `lmux inspector read` 讀取 **Inspector 終端機** 輸出時，
  系統預設在 `lmux` App 端完成本機 **雙層脫敏** 再回傳，保護憑證、個資與內部基礎設施資訊不被外洩，
  同時保留開發除錯所需脈絡，並支援以 `--raw` 明確讀取原文與在本機模型不可用時優雅降級。

  作為 在 lmux 中央終端機使用 AI agent 的使用者
  我想要 讓 `lmux inspector read` 預設先於本機完成機敏資料與 PII 脫敏再回傳
  這樣我就能 安心讓 agent 讀取右側終端機輸出而不外洩金鑰、個資或本機環境資訊

  背景:
    假設 目前的 **workspace** 已在中央開啟一個 **終端機 tab**
    而且 同一個 **workspace** 的 **Inspector 終端機** 處於開啟且非密碼輸入保護狀態

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/InspectorTerminalControlTests.swift
  場景: 預設讀取時自動以雙層脫敏遮蔽固定格式憑證與語意型個資並保留開發脈絡
    假設 本機 Apple Intelligence 語意模型可用
    而且 **Inspector 終端機** 輸出同時包含固定格式憑證、本機環境路徑、自然語言個資、非結構化帳密與一般開發除錯資訊
    當 中央 **終端機 tab** 透過 `lmux inspector read` 預設讀取輸出
    那麼 回傳內容應將固定格式憑證、本機環境資訊、自然語言個資與非結構化帳密替換為對應的脫敏佔位符
    而且 回傳內容應保留程式碼檔名、Git commit SHA、UUID、版號與一般錯誤訊息
    而且 結構化回傳中繼資料應標示已完成完整的 **雙層脫敏**

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/InspectorTerminalControlTests.swift
  場景: 指定 --raw 旗標時回傳未脫敏原文
    假設 **Inspector 終端機** 輸出包含可辨識的機敏測試字串與一般輸出
    當 中央 **終端機 tab** 透過 `lmux inspector read --raw` 讀取輸出
    那麼 回傳內容應完整保留原始終端機輸出而不執行 **雙層脫敏**
    而且 結構化回傳中繼資料應標示未執行脫敏

  @behavior @error-handling
  # @covered-by: App/Sources/lmux-apptest/InspectorRedactionTests.swift
  場景: 本機 Apple 模型不可用或推論逾時時優雅降級為第一層脫敏
    假設 本機 Apple Intelligence 語意模型目前不可用或推論逾時
    而且 **Inspector 終端機** 輸出包含固定格式憑證與本機環境路徑
    當 中央 **終端機 tab** 透過 `lmux inspector read` 預設讀取輸出
    那麼 系統仍應成功回傳結果而非失敗中斷
    而且 回傳內容應已遮蔽所有固定格式憑證與本機環境資訊
    而且 結構化回傳中繼資料應明確標示已降級為僅第一層脫敏並附帶降級原因

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/InspectorRedactionTests.swift
  場景: 第一層已遮蔽的內容不應被第二層重複擷取或破壞輸出結構
    假設 本機 Apple Intelligence 語意模型可用
    而且 **Inspector 終端機** 輸出在同一行混合了固定格式個資與自然語言個資
    當 系統對該輸出執行 **雙層脫敏**
    那麼 固定格式個資與自然語言個資都應被替換為各自的脫敏佔位符
    而且 最終輸出不得殘留內部中繼遮罩符號或損壞原始換行結構

  @e2e @error-handling
  # @covered-by: App/Sources/lmux-apptest/InspectorTerminalControlTests.swift
  場景: 密碼輸入保護期間不論是否指定 --raw 皆拒絕讀取
    假設 目前 **workspace** 的 **Inspector 終端機** 正處於密碼輸入保護狀態
    當 中央 **終端機 tab** 嘗試執行 `lmux inspector read` 與 `lmux inspector read --raw`
    那麼 兩次讀取操作都應被拒絕
