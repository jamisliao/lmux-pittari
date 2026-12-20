# language: zh-TW
功能: 讀取 Inspector 終端機輸出時預設執行本機雙層脫敏

  當中央 **終端機 tab** 的程式或 AI agent 透過 `lmux inspector read` 讀取 **Inspector 終端機** 輸出時，
  系統預設在 `lmux` App 端完成本機 **雙層脫敏** 再回傳，保護憑證、個資與內部基礎設施資訊不被外洩，
  同時保留開發除錯所需脈絡，並支援以 `--raw` 明確讀取原文與在本機模型不可用時優雅降級。

  作為 在 lmux 中央終端機使用 AI agent 的使用者
  我想要 讓 `lmux inspector read` 預設先於本機完成機敏資料與 PII 脫敏再回傳
  這樣我就能 降低 agent 讀取右側終端機時洩漏金鑰、個資或本機環境資訊的風險

  呼叫端 → App 檢查讀取權限 → 本機規則遮蔽 → 本機語意掃描 → App 組合結果與狀態

  背景:
    假設 目前的 **workspace** 已在中央開啟一個 **終端機 tab**
    而且 同一個 **workspace** 的 **Inspector 終端機** 處於開啟狀態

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

  # 固定格式與讀取範圍
  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/InspectorRedactionTests.swift
  場景: 加密私鑰標頭後的空行不會中斷遮蔽
    假設 加密私鑰標頭後有空行，私鑰結束後有一般錯誤訊息
    當 預設讀取輸出
    那麼 私鑰標頭與本文都應遮蔽，後續錯誤訊息應保持原樣

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/InspectorRedactionTests.swift
  場景: 超長標頭不殘留憑證尾端
    假設 輸出包含超長的 Authorization、Cookie 與 Set-Cookie 值
    當 預設讀取輸出
    那麼 每個欄位值都應完整遮蔽，包含最末端的內容
    而且 下一行的一般輸出應保持原樣

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/InspectorRedactionTests.swift
  # @covered-by: App/Sources/lmux-apptest/InspectorTerminalControlTests.swift
  場景: 讀取範圍從可辨識的私鑰中間開始
    假設 私鑰起點在要求範圍之前且仍可從本機上下文辨識
    當 只讀取包含私鑰尾段與後續訊息的範圍
    那麼 回傳內容應遮蔽私鑰尾段並保留後續訊息
    而且 不得回傳要求範圍之前的文字

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/InspectorRedactionTests.swift
  場景: 完整與壓縮形式的 IPv6 地址受到相同保護
    假設 輸出混合完整、首尾壓縮及全字母的 IPv6 地址，以及程式碼 Foo::Bar
    當 預設讀取輸出
    那麼 所有地址都應遮蔽且 Foo::Bar 應保持原樣

  # 語意結果與輸出完整性
  @behavior @error-handling
  # @covered-by: App/Sources/lmux-apptest/InspectorRedactionTests.swift
  場景: 模型將機敏值誤填為未知分類
    假設 模型正確指出機敏文字，卻把該值填入未知分類
    當 預設讀取輸出
    那麼 該文字應替換為固定的通用遮罩
    而且 回應中不得重現該機敏值

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/InspectorRedactionTests.swift
  場景: 部分重疊的敏感文字都受到完整遮蔽
    假設 模型指出的兩段機敏文字只有中間部分重疊
    當 預設讀取輸出
    那麼 兩段的開頭、重疊部分及尾端均不得外露
    而且 兩側的一般文字應保持原樣

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/InspectorRedactionTests.swift
  場景: 多語言內容中重複出現的人名不會破壞相鄰文字
    假設 模型辨識的人名在含有組合重音、表情符號與已遮蔽憑證的多行文字中重複出現
    當 預設讀取輸出
    那麼 每處人名都應遮蔽
    而且 重音、表情符號、既有憑證遮罩與換行應保持原樣

  @behavior @error-handling
  # @covered-by: App/Sources/lmux-apptest/InspectorRedactionTests.swift
  場景: 無法解析的模型回應不能當作查無機敏資料
    假設 模型回傳無法解析的內容
    當 預設讀取包含憑證的輸出
    那麼 僅回傳第一層脫敏結果且憑證仍受保護
    而且 模式為 regex-only 且降級原因為 error

  @behavior @error-handling
  # @covered-by: App/Sources/lmux-apptest/InspectorRedactionTests.swift
  場景: 後續分塊逾時不得宣告完整掃描
    假設 前段語意掃描已命中個資，後段掃描逾時
    當 預設讀取輸出
    那麼 整份結果應等同只有第一層脫敏的輸出
    而且 模式為 regex-only，降級原因為 timeout 且不計入語意命中

  # 請求與診斷
  @e2e @error-handling
  # @covered-by: App/Sources/lmux-apptest/InspectorTerminalControlTests.swift
  場景: 非布林的原文讀取要求不能取得原文
    假設 **Inspector 終端機** 輸出包含可辨識的測試憑證
    當 呼叫端透過控制 socket 分別以數字 1 和字串 "true" 作為 JSON 欄位 raw 的值讀取輸出
    那麼 兩次回應都應遮蔽憑證
    而且 兩次回應的脫敏模式都不得為 raw

  @behavior @error-handling
  # @covered-by: App/Sources/lmux-apptest/InspectorRedactionTests.swift
  場景: 語意掃描失敗時診斷紀錄不洩漏內容
    假設 終端機原文與無法解析的模型回應包含不同的機敏測試標記
    當 預設讀取輸出並記錄降級原因
    那麼 診斷紀錄應能辨識解析失敗
    而且 不得包含任一測試標記或模型回應原文
