# Design: Inspector 終端機讀取雙層本機脫敏（inspector-read-redaction）

## Approach

在 `lmux` App 端的控制 socket 處理流程（`inspector.read`）中，於讀取 **Inspector 終端機** PTY 緩衝區之後、序列化回應之前，插入一條 100% 本機執行的 **雙層脫敏** 管線：

```text
lmux inspector read [--raw] [--lines N | --viewport | --all] [--json]
        │
        ▼ (Unix domain socket: control.sock)
  App Control Socket Handler (inspector.read)
        │
        ├─ 1. 權限與密碼輸入保護檢查（既有邏輯；密碼輸入期間一律拒絕）
        ├─ 2. 讀取 PTY 緩衝區（既有限制：最多尾端 10,000 行 / 1 MiB）
        ├─ 3. 若 raw == true ──► 直接回傳原文（redaction.mode = "raw"）
        └─ 4. 若 raw == false（預設）──► InspectorOutputRedactor.redact(text)
                │
                ├─ Layer 1（確定性規則 + 本機環境快取，~1 ms）
                │     ├─ 產出 finalText（替換為 [REDACTED_<TYPE>]）
                │     └─ 產出 llmText（替換為超短中性遮罩 ***，並過濾純遮罩行）
                │
                ├─ Layer 2（Apple FoundationModels 語意掃描，逾時保護 + 分塊）
                │     ├─ 以精簡對比式 Prompt（~380 tokens）擷取剩餘機敏值（exactText + placeholder）
                │     ├─ 過濾空值、含 *** 或非逐字出現的 span
                │     └─ 依長度由長到短於 finalText 上精準替換
                │
                └─ 回傳 finalText + redaction 中繼資料
                      - mode: "hybrid" | "regex-only" | "raw"
                      - fallbackReason?: "unavailable" | "timeout" | "error"
                      - layer1Hits: Int, layer2Hits: Int
```

### 為什麼 Layer 1 傳給 Layer 2 要用 `***` 中性遮罩？

實測 Apple 本機 `FoundationModels`（~3B 參數、8,192 tokens 上限）顯示：若直接把 `[REDACTED_TW_ID]`、`[REDACTED_PHONE]`、`[REDACTED_CARD]` 等具語意標籤送進第二層，小模型會被欄位名加長標籤吸引而重複擷取（浪費輸出預算並導致同區其他個資漏抓）。改以超短中性 `***` 取代並過濾純遮罩行後，重複擷取歸零，語意層召回率顯著提升且推論更快。

## Key Decisions

> See [docs/adr/0007-inspector-read-hybrid-redaction.md](../../../docs/adr/0007-inspector-read-hybrid-redaction.md).

1. **在 `lmux` App 端執行雙層脫敏，而非 `lmux-cli` 端**
   - 原文在預設模式下不會跨越控制 socket 傳出，減少暴露面。
   - App 端可直接共用既有 `FoundationModels` 執行環境與推論閘門（參考 `LocalDigestModel`），避免 CLI 每次啟動重載或分散實作。
   - **取捨**：需在控制 socket 協定中為 `inspector.read` 新增可選布林欄位 `raw`（預設 `false`）與回應欄位 `redaction`。

2. **確定性 Layer 1 + 本機語意 Layer 2 混合架構，搭配 `***` 中性中繼遮罩**
   - **Layer 1（確定性保底）**：涵蓋 PEM/SSH 私鑰整塊、JWT、常見雲端／服務 API key prefix（OpenAI/Anthropic/AWS/GitHub/Slack/Google）、Webhook URL、`Cookie`/`Set-Cookie`/`Authorization` 標頭值、Email、IPv4/IPv6、信用卡號、台灣身分證字號、台灣手機號碼，以及快取的本機 `$HOME`、`$USER` 與 `~/.kube/config` 的 `current-context`（直接解析檔案或快取，避免每次讀取啟動 `kubectl` 子程序）。
   - **Layer 2（語意補強）**：專注捕捉 Regex 無法穩定處理的四類語意機敏值（無前綴帳密參數與設定值、中英文人名與實體地址、非固定格式銀行／護照／生日、內部 hostname 與私有 cluster 名稱），並透過正反對比式 Few-Shot 明確排除程式碼檔名、變數名、Git SHA、UUID、版號與一般錯誤訊息。
   - **分塊策略**：當過濾後的 `llmText` 超過單次安全字元上限時，按行切塊依序掃描並合併 span，避免觸及 8,192 token 上限。

3. **優雅降級（Graceful Degradation）而非 Fail-Closed**
   - 當本機 Apple `FoundationModels` 不可用（macOS 版本不符、未啟用 Apple Intelligence、模型尚未就緒）或單次推論超過逾時上限時，回傳 Layer 1 確定性脫敏結果，並在 `--json` 的 `redaction` 物件標示 `mode: "regex-only"` 與 `fallbackReason`（純文字模式則於 stderr 輸出簡短降級提示，不汙染 stdout）。
   - 確保工具在舊系統或模型忙碌時仍可用，同時不讓呼叫端誤以為已完成語意掃描。

## Components

- **`InspectorOutputRedactor`（新增，位於 `App/Sources/LmuxUI/` 或 `Core/Sources/` 適合共用之模組）**
  - `Layer1RegexRedactor`：封裝確定性正則規則集與本機環境資訊快取（`$HOME`、`$USER`、`~/.kube/config` `current-context`），同時產出 `finalText` 與 `llmText`。
  - `Layer2SemanticRedactor`：以 `#if canImport(FoundationModels)` 封裝 Apple `SystemLanguageModel.default` 呼叫、精簡對比式 Prompt、分塊與逾時控制，並提供 protocol 介面讓單元／行為測試可注入 mock（不依賴實體模型即可驗證降級、逾時與中繼遮罩邊界）。
- **Control Socket Handler（`inspector.read`）**
  - 解析 `raw: Bool?`（預設 `false`）；密碼輸入保護檢查維持最優先。
  - 呼叫 `InspectorOutputRedactor`，將 `text` 與 `redaction` 中繼資料寫入回應。
- **`lmux-cli`（`App/Sources/lmux-cli/`）**
  - `inspector read` 新增 `--raw` 旗標並更新 usage 說明。
  - `--json` 輸出包含 `redaction` 欄位；非 `--json` 模式於降級時在 stderr 印出精簡提醒。
- **Tests**
  - 行為測試：驗證 Layer 1 規則、`$HOME`/`$USER`/k8s context、`***` 中繼遮罩不殘留、模擬 Layer 2 不可用／逾時的優雅降級，以及白名單（Git SHA / UUID / 檔名）零誤報。
  - E2E 測試（`App/Sources/lmux-apptest/InspectorTerminalControlTests.swift`）：驗證預設脫敏、`--raw` 原文與密碼保護拒絕。
