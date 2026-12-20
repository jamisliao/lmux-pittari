# 驗證交接紀錄（inspector-read-redaction）

> 本文件由 `/upbeat:apply` 完成 Task 8–27 後彙整之實測證據，交由 `/upbeat:verify` 獨立驗證。**未覆寫** `status.yaml` 的 `verification` 欄位。

## T35 接續 T26 實機驗收（2026-12-20）— S01 FAIL

候選 `a3e263eaa1266e38c1b94940d10f673e6ea97eac`，macOS 27.0.1（26A434）。以專案 SDK 參數建置 Debug `lmux`、`lmux-cli`。一般 App 使用預設 FoundationModels，未注入模型。暫存 HOME、CFFIXED_USER_HOME、設定、工作目錄及狀態目錄隔離，沿用登入 UID，未驗證獨立 macOS 帳號。停用 shell 歷史與 App 輸出紀錄。中央終端以相同 pane 身分及隔離 socket 開啟 Inspector、送入合成資料，先用 `--raw` 在記憶體確認 11/11 原值存在。以下各讀一次，僅留統計。

| 中央終端命令 | 正例命中 | 漏判 | 負例未逐字保留 | 可觀察解析錯誤 | 降級 | 耗時 | exit | 判定 |
|---|---|---|---|---|---|---|---|---|
| `lmux inspector read --json` | 6/6 | 0 | 1/5（SHA） | 0 | 0 | 2930.7 ms | 0 | FAIL |
| `lmux inspector read` | 5/6 | 內部主機 | 2/5（SHA、UUID） | 0 | 0 | 3428.8 ms | 0 | FAIL |

兩次都遮住 HOME、固定憑證、姓名、地址與帳密，保留檔名、版本、一般錯誤。JSON 為 hybrid，無 fallbackReason，layer1Hits 2、layer2Hits 5 與 7 個遮罩相符，含多出的 PII。純文字有 7 個遮罩。兩次 stderr 皆空。純文字無結構化中繼資料，依輸出及警告判讀。單次結果無法推估長期召回率。

**S03 降級對照**。同版另一個隔離 workspace 使用 `LMUX_HEADLESS=1`。依 `InspectorOutputRedactor.default(headless:)` 此模式固定停用模型。JSON 為 regex-only，fallbackReason unavailable，layer1Hits 2、layer2Hits 0，stderr 空。純文字降級提示只在 stderr。兩次均命中 2/6、漏全部 4 個語意項、誤判 0/5、無可觀察解析錯誤、exit 0，JSON 15.7 ms、純文字 6.4 ms。此對照不計入真實模型結果。

## 歷史紀錄（T8–27，以下 NOT_RUN 為當時狀態）

### 測試環境與版本

- **起始 SHA（Task 8 基準）**：`6bdd43f`（前次設計修訂 `d321830`，前次驗證對象 `b45813d` issues-found=9，嚴格解析已於 `21dd855` 加入）
- **隔離主線基準 SHA**：`1d6748d`（`/Users/jamisliao/projects/lmux`，`main`）
- **候選實作提交**：`cfcfbb1`（Task 25–27 基準與交接；`ca083ca` 為 Task 24 取消/並行；後續審查修復見最新 commit）
- **機型 / OS**：Apple M5 Max、64 GiB RAM、arm64、macOS 27.0.1（Build `26A434`）
- **Build 模式**：`App/scripts/apptest.sh`（Debug / `-Onone`）
- **情境涵蓋**：`features/inspector-read-redaction.feature` 共 **16/16** 情境皆已具備 `# @covered-by:` 與通過之自動化測試。

## 總覽（PASS / FAIL / NOT_RUN）

| 類別 | 項目 | 狀態 | 結果 / 備註 |
|---|---|---|---|
| Task 8–24 實作與測試 | `App/scripts/apptest.sh --inspector-redaction` (`B`) | **PASS** | `83/83`（exit `0`） |
| Task 8–24 實作與測試 | `App/scripts/apptest.sh --inspector-terminal cli-control` (`E`) | **PASS** | `47/47`（exit `0`） |
| Task 25 效能與記憶體 | 1 MiB 未閉合私鑰（Debug） | **PASS** | `72.91 ms`（`< 100 ms`），process peak RSS `43.5 MB` |
| Task 25 效能與記憶體 | 1 MiB 無命中重複符號 `@.:!@.:!@:`（Debug） | **PASS** | `45.58 ms`（`< 100 ms`），0 hits，peak RSS `43.5 MB` |
| Task 25 效能與記憶體 | 1 MiB 10 萬筆高密度 Email 有界拒絕（`maxIntervals=20_000`） | **PASS** | `69.41 ms`（`< 100 ms`），`failedClosed=true`，peak RSS `43.5 MB` |
| Task 25 資源上限核對 | 候選/區間/輸出位元組與逾時上限 | **PASS** | 預設 `maxLayer1Intervals=20_000`、`maxLayer1OutputBytes=4 MiB`、`maxSemanticCandidates=512`、`maxSemanticCandidateBytes=64 KiB`、`maxSemanticIntervals=20_000`、`maxOutputBytes=4 MiB`、`perChunkTimeout=8s`、`totalTimeout=15s`、`totalDeadline=25s`（低於 CLI 30s） |
| Task 26 實機模型探測 | `FoundationModels` 獨立合成語意探測（無 mock、無私人資料） | **PASS（低召回警告）** | `SystemLanguageModel.default.availability == available`；JSON 嚴格解析成功（0 解析錯誤、0 降級）、延遲 `905.4 ms`、誤判 `0/5`、合成召回 `1/4`（僅命中 `NAME`，漏判 `INTERNAL_HOST`、`ADDRESS`、`CREDENTIAL`） |
| Task 26 實機 App E2E | 未注入 mock 的 `lmux.app` workspace 執行 CLI 預設/純文字讀取 | **NOT_RUN** | 本輪僅以獨立 Swift 程式直連 `FoundationModels` 使用相同 `instructions` 探測，未透過未 mock 之 GUI `lmux.app` workspace 實機驗收 |
| Task 27 Core 測試 | `swift test --package-path Core` (`C`) | **PASS** | `223/223` tests in 19 suites（exit `0`） |
| Task 27 Digest 對照 | `App/scripts/apptest.sh --workspace-digest` (`D`) | **FAIL（與主線完全相同）** | 候選 `125 passed, 15 failed`（exit `1`）；主線 `1d6748d` `125 passed, 15 failed`（exit `1`）；`diff` 兩邊失敗清單完全一致（0 筆候選新增回歸） |
| Task 27 全套 App 測試 | `App/scripts/apptest.sh` (`F`) | **FAIL** | exit `1`（20m40s）；失敗分列如下 |

## Task 25 補充：1 MiB `repetitivePunct` 診斷說明

舊版測試字串 `"a@b.c:d:e:" * 100_000` 經實測會命中 **100,000 筆合法 Email**（為 `maxLayer1Intervals=20_000` 的 5 倍），並非 ReDoS。在無上限 `redact` 下（Debug `-Onone`）耗時 `140.69 ms`；在控制端實際使用的 `redactBounded(..., maxIntervals: 20_000)` 下則於 `69.41 ms` 立即 fail-closed 回傳 `.budgetExceeded`。已拆分為「無命中重複符號 1 MiB（`45.58 ms`）」與「10 萬筆高密度 Email 有界拒絕（`69.41 ms`）」兩個獨立斷言。

## Task 27 `F`（`App/scripts/apptest.sh`）完整失敗清單

執行期間後半段 `screen locked: true`（screens: 2）。

### 1. 兩邊皆失敗（主線 `1d6748d` 與候選完全相同，共 15 項）
- `[workspace-digest history] History shows pending Trash with zero remaining sessions and no open prompt`
- `[workspace-digest history] Relaunched History exposes the retry without any old prompt or full session ID`
- `[workspace-digest history] activate the mounted History Retry Trash button through accessibility`
- `[workspace-digest] Reopening Digest drops a published summary after its source moves`
- `[workspace-digest] Returning to an active Ask drops its published digest and retries the read`
- `[workspace-digest] terminal CLI mounts the warm overview and collapsed timeline while inference is suspended` (`labels=[]`)
- `[workspace-digest] clicking the mounted CLI Ask timeline reveals both persisted summaries` (`clicked=false labels=[]`)
- `[workspace-digest] terminal CLI mounts silent legacy context with chunks without an overview` (`labels=[]`)
- `[workspace-digest] terminal CLI mounts silent legacy context with an unavailable model` (`labels=[]`)
- `[workspace-digest] mounted compact Inspector uses 脈絡 and drops the Diff tab` (`labels=[]`)
- `[workspace-digest] mounted wide Inspector exposes 脈絡摘要 and opens it by clicking the tab`
- `[workspace-digest] clicking the alpha sidebar row mounts its persisted overview and timeline` (`labels=[]`)
- `[workspace-digest] alpha updates the mounted Git footer, titlebar and preview list`
- `[workspace-digest] clicking the beta sidebar row mounts its persisted overview and timeline` (`labels=[]`)
- `[workspace-digest] beta updates the mounted Git footer, titlebar and preview list`

### 2. 僅在 `F` 觀察到（非 redaction 模組，未對主線單獨重跑確認）
- `[liquid-glass-telemetry] the mounted Trace and Git footer clear when switching to a non-Git workspace without an agent`（`105/106`，`populated=false empty=false`）
- `[scrollback] a plain shell pane reaches its prompt (shell integration: nothing running)`（`15/16`；後續 `scrollback restore` `10/10 PASS`，當時 `screen locked: true`）

### 3. 與本次變更直接相關之套件結果
- `inspector-redaction`: `83/83 PASS`
- `inspector-terminal/cli-control`: `47/47 PASS`
- `inspector-ask`: `115/115 PASS`
- `compat`: `93/93 PASS`
- `Core`: `223/223 PASS`

## 交接給 `/upbeat:verify` 的待確認項目

1. **Task 26 實機 prompt 召回率偏低（1/4）**：獨立探測中 Apple `FoundationModels` 只抓到 `NAME`，漏判了 `INTERNAL_HOST`、`ADDRESS` 與非結構化密碼 `CREDENTIAL`（誤判 0/5、延遲 905.4 ms）。此項需在 `/upbeat:verify` 決定是否接受已知限制或後續另案調優 Prompt／Few-Shot。
2. **Task 26 未 mock 之 `lmux.app` workspace 實機驗收**仍為 `NOT_RUN`。
3. **`F` 中 2 項非 redaction 失敗**（`liquid-glass-telemetry`、`scrollback`）尚未於未鎖屏之 `main` 上做對照重跑。
