# Proposal: Inspector 終端機讀取雙層本機脫敏（inspector-read-redaction）

## Why

導入脫敏前，`lmux inspector read` 會將右側 **Inspector 終端機** 的 PTY 緩衝區原文直接回傳給呼叫端（例如在中央 **終端機 tab** 執行的 Claude Code、Codex 或 **Antigravity**）。開發者在右側終端機執行指令、除錯或檢視 log 時，輸出常包含：

- **高風險憑證與金鑰**：API key、JWT、PEM/SSH 私鑰、Webhook URL、Cookie/Session、CLI 帳密參數
- **個人識別資訊（PII）**：中英文姓名、身分證字號、手機號碼、Email、實體地址、信用卡號、銀行帳號、生日、護照號碼
- **本機與內部基礎設施資訊**：本機使用者帳號、家目錄路徑、IP 位址、內部 hostname 與 Kubernetes context／cluster 名稱

若未經本機脫敏就直接交給外部雲端 AI agent，會造成機敏資訊外洩風險。同時，單靠正則規則無法捕捉自然語言個資與非結構化帳密，而單靠本機小模型（Apple `FoundationModels`）在長高熵字串與固定格式上有非決定性與 8,192 token 上限問題。因此需要一套在 `lmux` App 端執行的**雙層本機脫敏管線**，預設保護每次讀取，同時保留明確的 `--raw` 原文讀取選項。

本次修訂處理三種風險。讀取視窗可能切掉憑證起點，模型可能回傳無效結果，控制請求也可能把數字誤當成布林值。保護範圍涵蓋可辨識的固定格式、已取得的本機環境值與通過驗證的語意命中。缺少上下文的片段及未識別的自然語言機敏值仍可能漏判。`hybrid` 表示掃描完成，不能證明輸出不含任何機敏值。

## What Changes

1. **預設開啟本機雙層脫敏，新增 `--raw` 原文旗標**
   - `lmux inspector read` 預設先經由本機 **雙層脫敏** 後再回傳結果；控制 socket 只傳回完成脫敏流程的文字。
   - 新增 `--raw` 旗標，供使用者或授權流程明確要求讀取未脫敏原文。
   - `--json` 回應新增脫敏狀態中繼資料（例如實際執行的脫敏模式與降級原因），方便呼叫端判斷是否已完整執行雙層掃描。

2. **在 `lmux` App 端建立雙層脫敏引擎**
   - **第一層（確定性規則與本機環境掃描）**：以毫秒級確定性規則攔截固定格式機敏值（PEM/SSH 私鑰整塊、JWT、常見雲端/服務 API key 與 Webhook、`Cookie`/`Set-Cookie`/`Authorization` 標頭值、Email、IPv4/IPv6、信用卡號、台灣身分證字號、台灣手機號碼，以及本機 `$HOME`、`$USER` 與目前 `kubectl` context）。
   - **第二層（Apple 本機語意掃描）**：將第一層已用短中性遮罩取代的文字（並略過純遮罩行）送入 Apple `FoundationModels`（`SystemLanguageModel.default`），以精簡對比式 Prompt 補抓語意型機敏值（中英文姓名、實體地址、銀行／護照／生日等非固定格式 PII、非結構化帳密參數、內部 hostname 與私有 cluster 名稱），由 App 驗證候選文字並選用固定的 `[REDACTED_*]` 標籤，同時保留 Git SHA、UUID、程式碼檔名、版號與一般錯誤訊息等開發脈絡。

3. **優雅降級與資源保護**
   - 當本機 Apple `FoundationModels` 不可用（例如未啟用 Apple Intelligence、裝置或系統不支援）或推論逾時時，不中斷讀取：仍回傳第一層確定性脫敏結果，並在輸出中繼資料標示為降級模式（僅第一層）。
   - 長輸出採分塊處理以維持在模型上下文上限內；既有密碼輸入保護期間仍維持直接拒絕讀取。

4. **保護讀取邊界與回應**
   - 只有 JSON 布林值 `true` 可以啟用原文讀取。省略、數字及字串均走預設脫敏。密碼保護優先於所有讀取模式。
   - 可辨識的跨界私鑰及長標頭需完整遮蔽落在請求範圍內的部分。不得回傳範圍外的上下文。
   - 第一層無法安全完成時拒絕讀取。任一必要分塊失敗時只回傳第一層結果及原因。診斷不得包含終端機內容、模型回應或命中文字。

## Impact

- **受影響元件**：
  - `lmux` App 端控制 socket 處理層（`inspector read` handler）與新增的本機脫敏引擎模組
  - `lmux-cli` 的 `inspector read` 參數解析（新增 `--raw`）與 usage 說明
  - `App/Sources/lmux-apptest/InspectorTerminalControlTests.swift`（補充預設脫敏、`--raw` 與降級行為驗證）
- **相容性與風險**：
  - 行為變更：`lmux inspector read` 預設改為回傳脫敏後文字（原本為原文）；既有測試或依賴原文中含本機路徑／假機敏值的呼叫端需改用 `--raw` 或改以非機敏標記驗證。
  - 延遲影響：啟用第二層語意掃描時，單次讀取會增加數秒本機推論時間；透過跳過純遮罩行、短遮罩與逾時降級控制延遲上限。
  - 隱私性：所有掃描與替換均 100% 於本機執行，不呼叫任何外部網路服務。
- 相容性邊界：保留既有三種模式、舊版 App 缺少中繼資料時的 CLI 行為與現有 workspace 授權。`--raw` 是呼叫端選項，不代表已經人工核准。新增核准流程、部分成功模式及 Workspace Digest 功能修復不在本次範圍。
