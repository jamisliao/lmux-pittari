# Design: Inspector 終端機讀取雙層本機脫敏（inspector-read-redaction）

## Approach

在 `lmux` App 端的控制 socket 處理流程（`inspector-read`）中，於讀取 **Inspector 終端機** PTY 緩衝區之後、序列化回應之前，插入一條 100% 本機執行的 **雙層脫敏** 管線：

```text
lmux inspector read [--raw] [--lines N | --viewport | --all] [--json]
        │
        ▼ (Unix domain socket: control.sock)
  App Control Socket Handler (inspector-read)
        │
        ├─ 1. 權限與密碼輸入保護檢查（既有邏輯；密碼輸入期間一律拒絕）
        ├─ 2. 讀取 PTY 緩衝區（既有限制：含前文最多 10,000 行 / 1 MiB，另記請求範圍）
        ├─ 3. 若 JSON raw 為布林 true ──► 直接回傳原文（redaction.mode = "raw"）
        └─ 4. 其餘情況（預設）──► InspectorOutputRedactor.redact(text)
                │
                ├─ Layer 1（確定性規則 + 本機環境快取）
                │     ├─ 產出 finalText（替換為 [REDACTED_<TYPE>]）
                │     └─ 產出 llmText（替換為超短中性遮罩 ***，並過濾純遮罩行）
                │
                ├─ Layer 2（Apple FoundationModels 語意掃描，逾時保護 + 分塊）
                │     ├─ 以精簡對比式 Prompt（~380 tokens）擷取剩餘機敏值（exactText + placeholder）
                │     ├─ 過濾空值、含 *** 或非逐字出現的 span
                │     └─ 在固定的 finalText 定位、合併命中區間並一次組合輸出
                │
                └─ 回傳 finalText + redaction 中繼資料
                      - mode: "hybrid" | "regex-only" | "raw"
                      - fallbackReason?: "unavailable" | "timeout" | "error"
                      - layer1Hits: Int, layer2Hits: Int
```

### 為什麼 Layer 1 傳給 Layer 2 要用 `***` 中性遮罩？

實測 Apple 本機 `FoundationModels`（~3B 參數、8,192 tokens 上限）顯示：若直接把 `[REDACTED_TW_ID]`、`[REDACTED_PHONE]`、`[REDACTED_CARD]` 等具語意標籤送進第二層，小模型會被欄位名加長標籤吸引而重複擷取（浪費輸出預算並導致同區其他個資漏抓）。改以超短中性 `***` 取代並過濾純遮罩行後，重複擷取歸零，語意層召回率顯著提升且推論更快。

### 2026-12-20 修訂範圍與信任邊界

本節定義目標行為。前次驗證對象為 `b45813d`。`21dd855` 已加入嚴格解析入口與診斷，仍需按本規格驗收。舊版 tasks.md 保留開發歷史，與本修訂衝突的替換、分類及型別處理以本設計為準。

控制請求、終端機輸出及模型回應都可能包含錯誤或不可信內容。App 負責授權、範圍判斷、分類映射及輸出。模型只能提議機敏文字與分類。CLI 只呈現結果，沿用現有缺少中繼資料時的相容行為。既有呼叫者仍能要求原文，這項功能降低誤傳風險，無法阻止有權讀取的 agent 主動使用 `--raw`。

| ID | 必須成立的條件 | 驗收依據 |
|---|---|---|
| INV-01 | 先確認 workspace 權限與密碼保護，再擷取文字。密碼輸入或安全鍵盤輸入期間所有模式都拒絕 | 預設與 raw 的 socket 拒絕案例 |
| INV-02 | 只有 JSON 布林 true 啟用原文 | 真實 socket 傳送布林、數字、字串、null 及省略欄位 |
| INV-03 | 所有非 raw 成功回應均涵蓋第一層已保護的原文區間，完整掃描另涵蓋通過驗證的語意區間 | 比對合成資料的預期區間聯集 |
| INV-04 | 遮罩只能由 App 產生，模型文字不得直接作為遮罩 | 未知分類與回填機敏字串的負向案例 |
| INV-05 | 狀態反映整次讀取，不能將失敗當作零命中 | 空陣列、損壞回應、後段逾時對照 |
| INV-06 | 限制擷取、推論、命中處理與輸出成本 | 高密度重複值、取消、並行請求及延遲量測 |
| INV-07 | 保留請求範圍內未遮蔽文字的順序、字元及換行 | 多語言、檔名、版本與錯誤訊息逐字比對 |
| INV-08 | 掃描全程在本機，診斷只記固定代碼、時間與計數 | 原文、模型輸入及回應各放入不同合成標記，紀錄中均不得出現 |

### 回應契約

| 條件 | App 的回應 |
|---|---|
| 權限不足、密碼保護或必要的第一層處理無法完成 | 拒絕，錯誤不得含終端機文字 |
| 通過檢查且明確要求原文 | `raw`，僅限原請求範圍，兩層命中數皆為零 |
| 語意服務可用，所有必要分塊成功或已無待掃描文字 | `hybrid`，無降級原因。合法空陣列代表零命中 |
| 模型不可用 | `regex-only/unavailable` |
| 任一必要分塊逾時 | `regex-only/timeout` |
| 推論閘門忙碌、解析、推論或第二層結果處理失敗 | `regex-only/error` |

所有降級都回傳同一份第一層結果，`layer2Hits = 0`。即使先前分塊找到姓名，也不提交部分結果，因此降級仍可能含自然語言個資。純文字模式在 stderr 提示降級，JSON 模式由中繼資料表達。取消或斷線後不再送出延遲回覆。診斷不得拼接模型內容、任意錯誤描述或呼叫端字串。

## Key Decisions

> See [docs/adr/0007-inspector-read-hybrid-redaction.md](../../../docs/adr/0007-inspector-read-hybrid-redaction.md).

1. **在 `lmux` App 端執行雙層脫敏，而非 `lmux-cli` 端**
   - 預設只傳出完成脫敏處理的文字。仍可能有未識別的機敏值。
   - App 端可直接共用既有 `FoundationModels` 執行環境與推論閘門（參考 `LocalDigestModel`），避免 CLI 每次啟動重載或分散實作。
   - **取捨**：需在控制 socket 協定中為 `inspector-read` 新增可選布林欄位 `raw`（預設 `false`）與回應欄位 `redaction`。

2. **確定性 Layer 1 + 本機語意 Layer 2 混合架構，搭配 `***` 中性中繼遮罩**
   - **Layer 1（確定性保底）**：涵蓋 PEM/SSH 私鑰整塊、JWT、常見雲端／服務 API key prefix（OpenAI/Anthropic/AWS/GitHub/Slack/Google）、Webhook URL、`Cookie`/`Set-Cookie`/`Authorization` 標頭值、Email、IPv4/IPv6、信用卡號、台灣身分證字號、台灣手機號碼，以及快取的本機 `$HOME`、`$USER` 與 `~/.kube/config` 的 `current-context`（直接解析檔案或快取，避免每次讀取啟動 `kubectl` 子程序）。
   - **Layer 2（語意補強）**：專注捕捉 Regex 無法穩定處理的四類語意機敏值（無前綴帳密參數與設定值、中英文人名與實體地址、非固定格式銀行／護照／生日、內部 hostname 與私有 cluster 名稱），並透過正反對比式 Few-Shot 明確排除程式碼檔名、變數名、Git SHA、UUID、版號與一般錯誤訊息。
   - **分塊策略**：當過濾後的 `llmText` 超過單次安全字元上限時，按行切塊依序掃描並合併 span，避免觸及 8,192 token 上限。

3. **優雅降級（Graceful Degradation）而非 Fail-Closed**
   - 當本機 Apple `FoundationModels` 不可用（macOS 版本不符、未啟用 Apple Intelligence、模型尚未就緒）或單次推論超過逾時上限時，回傳 Layer 1 確定性脫敏結果，並在 `--json` 的 `redaction` 物件標示 `mode: "regex-only"` 與 `fallbackReason`（純文字模式則於 stderr 輸出簡短降級提示，不汙染 stdout）。
   - 確保工具在舊系統或模型忙碌時仍可用，同時不讓呼叫端誤以為已完成語意掃描。

### KD-04　先辨識跨界私鑰，再限制輸出（INV-03、07）

在同一份終端機快照標出請求範圍。預設讀取可利用現有擷取上限內的前文辨認跨界區塊。先求原文命中與請求範圍的交集，再產生第一層結果。額外上下文不得進入模型、命中計數或回應。raw 維持原本裁切方式。

以下是 PEM 掃描流程示意，未經形式驗證。

```mermaid
stateDiagram-v2
    [*] --> Outside
    Outside --> Header: BEGIN 私鑰
    Header --> Header: 合法標頭或分隔空行
    Header --> Body: 首行金鑰本文
    Body --> Body: 後續本文
    Header --> Protect: END 或截斷
    Body --> Protect: END 或截斷
    Protect --> Outside: 記錄區間並繼續
```

接受 LF、CRLF 與連續多把私鑰。遇到下一個 BEGIN 時另起區塊。缺 END 時保護已讀標頭與連續本文，重新處理第一行明確非本文的文字。若只有 END，向前涵蓋快照內連續的金鑰本文。若兩端標記和可辨識上下文均缺失，無法可靠區分一般編碼資料與私鑰，不承諾識別所有片段。

### KD-05　按欄位語法遮蔽（INV-03、07）

Authorization、Cookie、Set-Cookie 的非空值從值起點掃至行尾。對有外層引號的 shell 標頭引數，掃至相配且未跳脫的結束引號，缺閉引號則保護到該行末。不可因內嵌引號、分號、最短長度或固定匹配上限而留下憑證尾端。接受對模糊行尾的保守多遮，保留後續獨立行。

### KD-06　固定分類（INV-04、08）

只接受該分塊可逐字定位、符合長度與邊界規則且不跨中繼遮罩的候選。分類對應固定的 CREDENTIAL、NAME、ADDRESS、PII、INTERNAL_HOST。允許這些類別的既有完整遮罩寫法。其餘可解碼的分類一律輸出 `[REDACTED_SENSITIVE]`，不把模型提供的任意字串轉寫成標籤。找不到的文字不得加入輸出。

### KD-07　不可變來源與區間聯集（INV-03、06、07）

固定第一層 finalText，先保留既有遮罩區間。模型輸入經過縮短與刪行，不能沿用它的偏移。只在 finalText 未保護的片段內以 literal 搜尋有效文字的每次出現，保留短 ASCII 識別字邊界。使用實際匹配的 UTF-16 半開區間，包含部分重疊的匹配。不得在已替換的文字上繼續尋找。

沿用第一層排序合併的原則。相交的語意區間取聯集，分類不同時使用通用遮罩。只相鄰的區間分開計算。僅選最長命中會漏掉部分重疊的尾端。依原順序一次組合未命中文字與固定遮罩，保留第一層遮罩。`layer2Hits` 計算實際輸出的語意遮罩數。

### KD-08　保留 JSON 型別（INV-01、02）

所有讀取入口在同一處檢查權限、密碼保護及 raw。辨認解碼後布林值的實際型別，避免數字橋接為 true。非布林值維持預設脫敏。直接傳 Swift 字典無法取代經過 socket JSON 解碼的驗收。

### KD-09　整層提交（INV-05、08）

沿用 ADR 0007 的降級決策。嚴格解析每個分塊的陣列及必要欄位。合法的 `[]` 可成功，截斷、無法解碼或欄位型別不符則依回應契約降級。保留三種既有模式，不引入部分成功。失敗原因只從程式定義的代碼選取。

### KD-10　IPv6 候選與驗證（INV-03、07）

先找完整候選，再交給系統 IPv6 解析器驗證。取消必須含數字的預篩。覆蓋 `::1`、`2001:db8::`、全字母及完整地址。排除時間與 `Foo::Bar` 等無效地址。若獨立字串同時符合程式符號與合法地址，優先遮蔽。

### KD-11　限制工作量（INV-06）

快照含前文合計最多 10,000 行及 1 MiB UTF-8。第一層沿用既有 1 MiB 壓力案例低於 100 ms 的驗收目標。每個分塊最多 8 秒，共用 15 秒推論預算。取消後保留推論名額至工作退出，忙碌時立即降級。不得在主執行緒等待模型。

以非 raw CLI 的 30 秒逾時作外部上限，總耗時須包含擷取、候選搜尋、合併、組字及回覆。候選先去重，限制累積區間及輸出配置，超出預算不可回傳半份結果。第二層停止時使用第一層，第一層無法完成時拒絕。以高密度重複命中量測各階段耗時及峰值記憶體。排序合併無法消除不同候選反覆搜尋全文的成本。

## Components

- **`InspectorOutputRedactor`（新增，位於 `App/Sources/LmuxUI/` 或 `Core/Sources/` 適合共用之模組）**
  - `Layer1RegexRedactor`：封裝確定性正則規則集與本機環境資訊快取（`$HOME`、`$USER`、`~/.kube/config` `current-context`），同時產出 `finalText` 與 `llmText`。
  - `Layer2SemanticRedactor`：以 `#if canImport(FoundationModels)` 封裝 Apple `SystemLanguageModel.default` 呼叫、精簡對比式 Prompt、分塊與逾時控制，並提供 protocol 介面讓單元／行為測試可注入 mock（不依賴實體模型即可驗證降級、逾時與中繼遮罩邊界）。
- **Control Socket Handler（`inspector-read`）**
  - 解析 `raw: Bool?`（預設 `false`）；密碼輸入保護檢查維持最優先。
  - 呼叫 `InspectorOutputRedactor`，將 `text` 與 `redaction` 中繼資料寫入回應。
- **`lmux-cli`（`App/Sources/lmux-cli/`）**
  - `inspector read` 新增 `--raw` 旗標並更新 usage 說明。
  - `--json` 輸出包含 `redaction` 欄位；非 `--json` 模式於降級時在 stderr 印出精簡提醒。
- **Tests**
  - 行為測試：驗證 Layer 1 規則、`$HOME`/`$USER`/k8s context、`***` 中繼遮罩不殘留、模擬 Layer 2 不可用／逾時的優雅降級，以及指定的 Git SHA、UUID、檔名反例。
  - E2E 測試（`App/Sources/lmux-apptest/InspectorTerminalControlTests.swift`）：驗證預設脫敏、`--raw` 原文與密碼保護拒絕。
