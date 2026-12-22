# 驗證交接紀錄（inspector-read-redaction）

> 本文件彙整 Task 8–27、T35–36、T47–50 與 `0ee2264` 修復後的重跑證據，交由 `/upbeat:verify` 獨立驗證。

## T51–52 apply（2026-12-20）

範圍限 `42fc5a9`（T51）及本次 T52 差異。同機 macOS 27.0.1 arm64，SwiftPM Debug，單獨執行 B（`App/scripts/apptest.sh --inspector-redaction`）。表內單位均為 ms，各案獨立要求 < 100。

| 無探針 B | 未閉合 PEM | 重複標點 | 密集命中 | 結果 |
|---|---:|---:|---:|---|
| 基準 1 | 83.58 | 67.97 | 75.91 | 159/159 |
| 基準 2 | 81.74 | 67.09 | 73.56 | 159/159 |
| 基準 3 | 84.33 | 69.80 | 74.86 | 159/159 |
| T52 1 | 64.25 | 54.51 | 43.05 | 162/162 |
| T52 2 | 66.59 | 55.05 | 42.63 | 162/162 |
| T52 3 | 65.70 | 54.43 | 42.69 | 162/162 |

修改前另用臨時探針量測。掃描器涵蓋 PEM、HTTP、IPv6。API key 已計入全部 regex。後處理從最後執行的 regex 結束算到返回。密集命中超限直接拒絕。總計用原測試計時，含探針開銷。

| 輪次及案例 | InputFlags | 掃描器 | 全部 regex | API key | 後處理 | 總計 |
|---|---:|---:|---:|---:|---:|---:|
| 1 PEM | 25.12 | 4.24 | 26.62 | 6.58 | 67.36 | 123.39 |
| 1 標點 | 22.21 | 18.00 | 24.74 | 3.40 | 42.01 | 106.99 |
| 1 密集 | 24.73 | 78.30 | 18.51 | 3.55 | 0.03 | 121.61 |
| 2 PEM | 25.33 | 4.12 | 26.30 | 7.26 | 65.55 | 121.34 |
| 2 標點 | 22.42 | 16.88 | 23.91 | 3.20 | 37.33 | 100.63 |
| 2 密集 | 23.17 | 66.38 | 16.23 | 2.41 | 0.05 | 105.87 |
| 3 PEM | 27.67 | 4.82 | 27.48 | 7.45 | 68.07 | 128.09 |
| 3 標點 | 20.35 | 15.48 | 21.32 | 2.82 | 39.17 | 96.35 |
| 3 密集 | 22.99 | 75.99 | 18.90 | 3.18 | 0.03 | 117.94 |

探針版三輪各有 3、3、2 個計時失敗，其他檢查通過。原基準未重現超時，不能據此認定波動原因。追加細分的三次 B 均通過，三案依序為 83.95/65.23/70.54、77.51/65.32/71.47、76.49/64.05/69.69。後兩次已補等價性測試。密集輸入的 IPv6 階段約 26 ms，PEM 的模型輸入過濾約 26 ms。

- InputFlags 改以連續 UTF-8 掃描。API key 仍完整比對。IPv6 在建立字串前排除無 `::` 且少於六個冒號的候選，保留六冒號搭配 IPv4 尾段。保留取消、上限及原過濾邏輯。
- 計時保留原樣本。PEM 標頭完整遮蔽，後續非 Base64 日誌逐字保留。另驗證 960,000 字元合法 Base64 正文全部遮蔽。標點兩路輸出均等於原文。密集命中回傳 `budgetExceeded`。新增純字母金鑰搭配 Unicode 及混合 IPv6 檢查。
- 移除探針後 B 連三次 exit 0。S24 兩路遮蔽通過，S25 有、無命中均拒絕且模型輸入數為 0。E（`App/scripts/apptest.sh --inspector-terminal cli-control`）54/54，C（`swift test --package-path Core`）Swift Testing 78/78、72/72、223/223，均 exit 0。

此結論只涵蓋 T51–52 apply。T49 仍豁免。其他套件與歷史限制未重新驗收。S01–25 逐項追蹤交由獨立 verify。

Final Decision: PASS_WITH_KNOWN_LIMITATIONS

## `0ee2264` / `4a39413` 重跑刷新（2026-12-20）

修補慢速診斷測試、補齊舊版 Layer 1 掃描器 `shouldStop` 輪詢與診斷代碼區分後（`0ee2264`），於 `4a39413`（與 `0ee2264` 僅差 `tasks.md`／`verify.md` 文件）重新執行：

- **PASS**
  - `B`（`--inspector-redaction`）：**156/156**（exit `0`；1 MiB：`pemMs=79.08`、`punctMs=66.05`、`denseMs=87.92`，RSS `43.5 MiB`）
  - `E`（`--inspector-terminal cli-control`）：**54/54**（exit `0`）
  - `C`（`swift test --package-path Core`）：**78/78**、**72/72**、**223/223**（exit `0`，socket p50 `4.21 ms`）
- **T47 獨立子行程量測（`4a39413`，Debug `-Onone`）**
  - `creds-64`: `scan=0.264` `copy=1.181` `l1=2.718 ms`, `peak=10,403,840 B`
  - `creds-128`: `scan=0.461` `copy=2.229` `l1=4.113 ms`, `peak=10,993,664 B`
  - `creds-256`: `scan=0.957` `copy=4.279` `l1=7.975 ms`, `peak=11,796,480 B`
  - `creds-512`: `scan=1.835` `copy=8.342` `l1=13.687 ms`, `peak=12,926,976 B`（8× → 7.06× 線性成長）
  - `common-prefix-256`: `l1=11.628 ms`, `peak=10,305,536 B`
  - `single-char-ok`: `l1=11.278 ms`, `peak=11,583,488 B`
  - `single-char-overflow`: `ok=false`, `l1=5.349 ms`, `peak=10,813,440 B`
  - `preserved-uuids-1000`: `l2Hits=0`, `abortOk=true`, `l1=7.264` `apply=0.814 ms`, `peak=9,764,864 B`
- **T48 真實 `FoundationModels` 分階段診斷（`4a39413`，5 輪合成樣本，無私人資料）**
  - 5/5 輪皆 6/6 正例全遮（`l1Masked=4/6` + `NAME`/`ADDRESS`）、5/5 負例保留、0 解析錯誤、`modelFlagNeg=[]`、`l2Ms` `1,397.7–2,112.1 ms`（`run 1–5`: `2112.1`, `1397.7`, `2109.0`, `1437.2`, `1449.9 ms`）。
- **FAIL（與隔離 `main` `1d6748d` 完全相同，`diff` 為空）**
  - `D`（`--workspace-digest`）：`125 (+3 hygiene) / 15 failed`（exit `1`，`D_DIFF_VS_MAIN=EMPTY`）
  - `--liquid-glass-telemetry`：`105/106`（exit `1`，`TEL_DIFF_VS_MAIN=EMPTY`）
  - `F`（全套 `apptest.sh`）：未在 `4a39413` 重跑（前次 `22ff168` 20m51s 結果為 D 的 15 項 + telemetry 的 1 項，去重後 16 項；`0ee2264` 僅修改脫敏模組與測試）。
- **SKIPPED（使用者豁免）**
  - `T49` 隔離 macOS 測試帳號實機 App 驗收與實機 `< 30 s` 量測（2026-12-20 豁免，未執行）。
- **驗證紀錄**：`status.yaml` 為 `verification: { status: passed, critical: 0, date: 2026-12-20 }`。

## T47–50 候選回歸交接（2026-12-20）

- **凍結候選 SHA（T46 結束）**：`22ff16853b757f32bd1e76b22ca69b7df2691f9b`（`22ff168`）
- **隔離主線基準 SHA**：`1d6748d828e50a66132b8f47fb15c11d2de79400`（`/Users/jamisliao/projects/lmux`，`main`）
- **測試機型 / 環境**：Apple M5 Max、64 GiB RAM（68,719,476,736 bytes）、macOS 27.0.1（Build `26A434`）、arm64；`F`、`D`、`telemetry` 全程 `display asleep: false, screen locked: false, screens: 2`。
- **情境雙向追蹤**：`features/inspector-read-redaction.feature` 共 **23/23**（18 `@behavior` + 5 `@e2e`），`# @covered-by:` 與測試內 `// @scenario:` 雙向核對缺漏皆為 **0**。

### PASS

| 項目 | 候選結果 | exit | 備註 |
|---|---:|---:|---|
| B (`--inspector-redaction`) | 156/156 | 0 | 單跑 14 s；1 MiB：`pemMs=75.98`、`punctMs=62.01`、`denseMs=69.05`（RSS `43.7 MiB`） |
| E (`--inspector-terminal cli-control`) | 54/54 | 0 | 含 `hostFallbackCLI` (S18) 與 `sameReplyFormats` |
| C (`swift test --package-path Core`) | 78/78、72/72、223/223 | 0 | 另 XCTest：`LmuxTranscriptTests` 22/22、`LmuxHooksTests` 30/30 |
| F 內紅線子套件 | `redaction` 156/156、`cli-control` 54/54、`scrollback` 16/16 | — | 1 MiB：`pemMs=72.91`、`punctMs=61.45`、`denseMs=68.45`（RSS `43.8 MiB`） |

### T47 候選版獨立子行程量測（Debug `-Onone`）

以暫存程式直連候選 `22ff168` 之 11 個 `App/Sources/LmuxUI/*.swift` 脫敏檔，**每個案例獨立子行程**量測真實個案峰值 RSS（`getrusage` `ru_maxrss`），未修改正式程式：

| 案例 | 輸入 bytes | 命中 / 保留 | 結果 | 階段耗時（ms） | 個案峰值 RSS |
|---|---:|---:|---|---|---:|
| `creds-64` | 5,183 | 64 欄 / 128 副本 | ok | `scan=0.281` `copy=1.185` `l1=2.849` | 10,354,688 B |
| `creds-128` | 10,367 | 128 欄 / 256 副本 | ok | `scan=0.470` `copy=2.391` `l1=4.315` | 10,911,744 B |
| `creds-256` | 20,735 | 256 欄 / 512 副本 | ok | `scan=1.056` `copy=5.156` `l1=7.878` | 11,649,024 B |
| `creds-512` | 41,471 | 512 欄 / 1,024 副本 | ok | `scan=1.844` `copy=8.691` `l1=13.780` | 12,763,136 B |
| `common-prefix-256` | 40,703 | 512 命中 | ok | `l1=10.849` | 10,141,696 B |
| `single-char-ok` | 20,011 | 10,001 命中 | ok | `l1=12.327` | 11,550,720 B |
| `single-char-overflow` | 25,011 | 超限（>20,000） | reject | `l1=5.924` | 10,780,672 B |
| `preserved-uuids-1000` | 48,000 | 1,000 保留 / `l2Hits=0` | ok + abortOk | `l1=8.134` `apply=0.908` | 9,633,792 B |

- 64 → 512 憑證數倍增 8×，`copyMs` 1.185 → 8.691 ms（7.3×，線性成長）。
- T25 兩個 1 MiB 案例在 `B` 與 `F` 均低於 100 ms（`pemMs=72.91–75.98`、`punctMs=61.45–62.01`）。

### T48 真實模型分階段診斷（候選 `22ff168`，T46 合成樣本，無私人資料）

以相同 `FoundationModels` `instructions`、`makeRedactionPrompt`、`SemanticRedactionParser.parseSpansStrict` 與 `SemanticSpanApplier.apply` 直連執行 5 輪，僅在記憶體比對，僅保存去識別統計：

| 輪次 | parse | `l1Ms` | `l2Ms` | `applyMs` | `l1Masked` | proposed | parsed | verbatim | `l2Hits` | `modelFlagNeg` | `finalLeakPos` | `finalBrokenNeg` |
|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|---|---|---|
| 1 | ok | 1.28 | 1,798.6 | 0.08 | 4/6 | 2 | 2 | 2 | 2 | `[]` | `[]` | `[]` |
| 2 | ok | 0.25 | 1,425.5 | 0.06 | 4/6 | 4 | 2 | 2 | 2 | `[]` | `[]` | `[]` |
| 3 | ok | 0.22 | 1,428.1 | 0.06 | 4/6 | 4 | 2 | 2 | 2 | `[]` | `[]` | `[]` |
| 4 | ok | 0.22 | 1,421.6 | 0.10 | 4/6 | 4 | 2 | 2 | 2 | `[]` | `[]` | `[]` |
| 5 | ok | 0.23 | 1,414.8 | 0.06 | 4/6 | 4 | 2 | 2 | 2 | `[]` | `[]` | `[]` |

- 5/5 輪皆為 6/6 正例全遮（第一層遮 `HOME`/`API_KEY`/`INTERNAL_HOST`/`PASSWORD` 4 項，第二層補 `NAME`/`ADDRESS` 2 項）、5/5 負例逐字保留、0 解析錯誤；第 2–5 輪多出的 2 筆提議在 `parseSpansStrict` 階段被過濾且非負例識別碼。
- 此為獨立診斷，**不能取代** T49 隔離 macOS 帳號下的實機 App 驗收。

### FAIL（候選與隔離 `main` 完全一致，0 筆新增回歸）

| 測試 | 通過（含 hygiene） | 失敗 | exit | 備註 |
|---|---:|---:|---:|---|
| 候選 D (`--workspace-digest`) | 125（+3 hygiene = 128） | 15 | 1 | 與 `main` 失敗名稱交集 15、候選新增 0、主線獨有 0 |
| 主線 D (`1d6748d`) | 125（+3 hygiene = 128） | 15 | 1 | 同機、同未鎖屏狀態 |
| 候選 `--liquid-glass-telemetry` | 105 | 1 | 1 | 唯一失敗同名 |
| 主線 `--liquid-glass-telemetry` (`1d6748d`) | 105 | 1 | 1 | 同機、同未鎖屏狀態 |
| 候選 F (`App/scripts/apptest.sh`) | 3,433（+3 hygiene = 3,436） | 16 | 1 | 20m51s；即 D 的 15 項 + telemetry 的 1 項，去重後 16 項 |

完整失敗名稱與下方「歷史 T27 第 1、2 節」完全相同（15 項 `workspace-digest` / `workspace-digest history` + 1 項 `[liquid-glass-telemetry] the mounted Trace and Git footer clear when switching to a non-Git workspace without an agent`）。未修改 Digest 或 Telemetry，離屏 UI 初始化維持獨立追蹤。

### NOT_RUN / SKIPPED（使用者豁免）

| 項目 | 狀態 | 原因與限制 |
|---|---|---|
| T49 隔離 macOS 測試帳號實機 App 驗收（S01、S03，各格式 10 次） | **SKIPPED**（未執行） | 使用者於 2026-12-20 決定先略過（免於切換隔離 macOS 測試帳號 GUI 工作階段）。未宣稱已通過實機驗收；自動化 `S01` 仍由 mock 測試覆蓋，`T48` 為獨立診斷 5/5 通過。 |
| 非 raw 完整 CLI（自擷取至回覆 < 30 s）實機量測 | **SKIPPED**（未執行） | 隨 T49 一併略過；E 的替身測試通過，T48 單塊 `l2Ms` 最高 1.80 s（遠低於單塊 8 s／整層 15 s）。 |

> 本次驗證修復提交 `0ee2264` 後，於無併行負載重跑 `B`（156/156 PASS、`pemMs=79.62`/`punctMs=65.81`/`denseMs=70.85`）與 `E`（54/54 PASS），皆 exit `0`。

## T36 回歸交接（2026-12-20）

T34 候選 `a3e263eaa1266e38c1b94940d10f673e6ea97eac`。T36 未直接切回此 SHA 執行。候選 B、E、C、D、F 的實際 HEAD 為 `fba4f1d37919c3a509c1d502a0c786be57c8d1f8`，追加 telemetry 單跑時為 `6cfc7a5e8bef59073e20649b9f3c86ae014f4907`。

`git diff --name-only a3e263e fba4f1d` 與 `git diff --name-only a3e263e 6cfc7a5` 均只列出 `beat/changes/inspector-read-redaction/` 下的 tasks.md 和 verify.md。兩次執行的 App、Core 均與候選相同。

隔離主線 `1d6748d828e50a66132b8f47fb15c11d2de79400` 乾淨。同機循序執行，兩次 D 開始及結束時均未鎖屏。命令代號見 [tasks.md](tasks.md#global-constraints)。耗時含建置與測試，不能作為一次讀取的延遲。

### PASS

| 候選測試 | 通過 | exit | 耗時 |
|---|---:|---:|---:|
| B | 117/117 | 0 | 16.7 s |
| E | 52/52 | 0 | 5.4 s |
| C | 三組 78/78、72/72、223/223 | 0 | 16.1 s |

- 逐一核對 16 個場景的 `@covered-by` 路徑與 `@scenario` 名稱。B 涵蓋 S03、04、06–14、16，E 涵蓋 S01、02、05、08、15。S01 的替身通過，實機結果另列。
- T28 嚴格解析及後塊失敗整層降級、T29 獨立雙冒號與程式符號、T30 行數與位元組邊界均通過。T30 限制取得文字後的快照，底層仍可能分配全文。
- 五項警告中，T31 密集標頭與超限拒絕、T32 提示結束標籤、T33 失敗訊息去識別、T34 捲動前後 raw 與預設切片通過。T35 見 FAIL。
- T25 候選 B 單次 1 MiB 未閉合私鑰 73.48 ms、無命中標點 46.50 ms，均低於 100 ms。高密度 Email 69.29 ms 並拒絕，程序峰值 RSS 44.6 MiB。
- T31 開發時同機 Debug 單次量測，基準 `3dfe453`，修正見 `2c7b98d`。以下為整次 `redactBounded` 的 ms，未在候選版重測這組倍增樣本。

| 組數 | 單值修正前 | 單值修正後 | 多組引號修正前 | 多組引號修正後 |
|---:|---:|---:|---:|---:|
| 64 | 0.909 | 0.150 | 1.896 | 0.402 |
| 128 | 3.235 | 0.262 | 5.845 | 0.776 |
| 256 | 12.050 | 0.518 | 21.861 | 1.566 |
| 512 | 52.174 | 1.012 | 78.707 | 3.130 |

T31 修正後 1 MiB 單值 1 區間 50.70 ms，多組引號 17,670 區間 63.39 ms，超過 20,000 區間 28.54 ms 回傳 budgetExceeded。三次讀取的程序峰值均為 213,090,304 bytes，含先前測試。

### FAIL

| 測試 | 通過 | 失敗 | exit | 耗時 |
|---|---:|---:|---:|---:|
| 候選 D | 125 | 15 | 1 | 74.8 s |
| 主線 D | 125 | 15 | 1 | 86.2 s |
| 候選 F | 3,392 | 16 | 1 | 1,252.3 s |
| 候選 telemetry 單跑 | 105 | 1 | 1 | 27.0 s |
| 主線 telemetry 單跑 | 105 | 1 | 1 | 31.4 s |
| T35 實機 S01 | 0 | 2 次讀取 | 均為 0 | 見 T35 |

D 兩邊失敗名稱交集 15，候選新增 0，主線獨有 0。逐名比對與下方歷史 T27 第 1 節完整清單相同，新增、消失均為 0。每版 D 各跑一次，無法排除偶發失敗。

F 依帶套件名的 PASS、FAIL 計數，另有 3 項 hygiene 通過，排除 1 行 harness 失敗摘要。B、E 在 F 內也各通過 117、52 項。D 與 F 去重後共 16 項失敗。

- F 的 Digest 失敗與 D 同名，兩次候選執行間未見差異。完整 15 項沿用下方「兩邊皆失敗」清單。
- F 另有 `[liquid-glass-telemetry] the mounted Trace and Git footer clear when switching to a non-Git workspace without an agent`（105/106），與歷史相同。追加 `App/scripts/apptest.sh --liquid-glass-telemetry` 單跑，兩版開始與結束時均未鎖屏，唯一失敗名稱皆與 F 相同。主線未跑完整 F。
- 歷史 `[scrollback] a plain shell pane reaches its prompt (shell integration: nothing running)` 本次未重現（16/16，restore 10/10）。跨輪結果不同，原因未確認。

T35 的 JSON 未逐字保留 SHA，純文字漏判內部主機且未逐字保留 SHA 與 UUID。實機驗收仍失敗。

### NOT_RUN

| 缺少量測或驗證 | 現有證據及限制 |
|---|---|
| 候選 B、E 單塊 ≤ 8 s、整層推論 ≤ 15 s、非 raw 自擷取至回覆 < 30 s | B 的逾時與降級測試通過。E 未輸出分段計時。T35 為 CLI 整次耗時，無單塊與整層計時。 |
| 候選 T31 分階段時間與各樣本獨立峰值 | 僅有開發時整次掃描時間與累計程序峰值。 |
| T35 獨立 macOS 帳號 | 已隔離工作環境，沿用登入 UID。 |

保留過往結果，交由 `/upbeat:verify` 獨立判定。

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
