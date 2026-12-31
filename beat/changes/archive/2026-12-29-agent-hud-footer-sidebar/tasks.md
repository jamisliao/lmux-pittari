# Agent HUD 實作計畫

> 執行時使用 `/beat:apply agent-hud-footer-sidebar`。依核取方塊追蹤驗證和實作。

**目標** 讓使用者在底部狀態列看目前終端機 tab 的活動摘要，並在 Inspector 查看同一來源的子 agent、配額和工具記錄。

**架構** Hook 與增量 transcript 讀取負責接收資料，依 pane、session 和配額群組隔離。Footer 和 Inspector 共用同一來源與畫面時鐘，計時時只重算已快取的資料。

**技術** Swift、SwiftUI、AppKit、Swift Testing、`lmux-apptest`。

## Quality Principles

**Testing** 以實際輸出、狀態和畫面驗證行為。固定時間的測試應能重現到期、遲到回報和兩個 tab 的隔離。

**Code** 每項任務以約 200 行新增程式碼、最多三個程式檔為目標。新檔以約 300 行為上限，到上限時沿職責拆分。

在現有 `feat/agent-hud-footer-sidebar` worktree 開始。若缺少 `App/Frameworks/GhosttyKit.xcframework`，依 `App/README.md` 執行 `scripts/bootstrap.sh`。各 task 先加入可重現的失敗案例，實作後跑該 task 的驗證並各自提交。Task 1 是依賴整合，先保存目前分支的相關基線結果。

### Task 1 — 整合 Claude status line 依賴

**來源** `feat/claude-statusline-telemetry` 的 `9a7c863`。主要重疊點為 `Core/Sources/LmuxHooks/HookSocket.swift`、`Core/Sources/lmux-hook/main.swift`、`App/Sources/LmuxUI/Agent.swift`、`AgentTelemetryStore.swift`、`Controller.swift`、`WindowFooterView.swift` 和 `InspectorTraceView.swift`。

- [x] 在目前分支跑 `swift test --package-path Core --filter 'SocketEndToEndTests|AgentTelemetryTests'`，以及 `App/scripts/apptest.sh` 的 `--liquid-glass-telemetry`、`--liquid-glass-workbench`、`--inspector-ask` 和 `--inspector-terminal` 專項。記錄退出碼、失敗階段與斷言。用 `git log --reverse --oneline HEAD..9a7c863` 核對來源提交，以 `git diff --name-only HEAD...9a7c863` 核對整合範圍。
- [x] 分批移植 status line payload、socket envelope、installer、bridge 和對應 Core 測試（`8ed885c`、`e05b36b`、`bb687ee`），再移植 App 的 session 驗證、選用設定、映射、Context 顯示與相關驗收（`821d844`、`69fb655`、`c94c44c`、`dd9f47e`、`9a7c863`）。用 `git show <commit> -- <path>` 逐組對照，保留現有 Antigravity、Inspector Terminal、Ask 與 Git diff 路徑。註冊 `App/Sources/lmux-apptest/main.swift` 的 `--statusline`，把 `App/scripts/apptest.sh` 的專項和預設 runner 一併接入。排除 Git lazy diff 的 `4ba9a4b`、`f882ae2` 和相關測試。從 UI 提交抽出 Context 部分，用量顯示和計時分別在 Task 6–8 接入。
- [x] 移植 socket 端到端測試時，用既有 `token(for:)` 取得測試 pane token，保留真實封包到 store 與既有 Context 斷言。用途混合的 fixture 一併移除 lazy Git 斷言和專用資料。保留目前 transcript 更新觸發條件，驗證 status line 開啟時，缺少的 token 或成本資料仍能從 transcript 更新。Task 7–8 配合最後的顯示型別驗收配額 UI。將全域 `accountRateLimits` 改為目前已核對的 Claude 綁定所有。測試缺少 session ID、尚未綁定、ID 不符和清除後才收到的回報都無法寫入配額。由現有 Hook 建立綁定，status line 提供遙測。執行 `swift test --package-path Core --filter 'StatusLine|SocketEndToEndTests|AgentTelemetryTests'` 和 `App/scripts/apptest.sh --statusline`，再重跑前一步四個 App 專項。

### Task 2 — 用量週期與畫面投影

**程式** `Core/Sources/LmuxTranscript/AgentTelemetry.swift`、`Core/Sources/LmuxTranscript/AgentQuota.swift`（新增，若既有型別放不下）。**測試** `Core/Tests/LmuxTranscriptTests/AgentQuotaTests.swift`（新增）。

- [x] 以固定 `now` 寫 `AgentQuotaTests`。覆蓋 Claude 兩個週期、Codex 每週、Antigravity 兩個空欄位、只有比例、只有重置時間、明確 0%、重置當下進入「等待更新」、另一窗口仍有效、下一份有效回報恢復顯示。
- [x] 沿用 status line 實作的 `RateLimitWindowSnapshot`、`AccountRateLimits` 可重用部分。百分比和重置時間獨立驗證。畫面投影由回報與 `now` 導出，欄位缺失時呈現「無資料」，`now >= resetsAt` 時讓該週期呈現「等待更新」。保留過期快取供後續回報替換。暴露每個產品適用的列、有效比例及可用的倒數秒數，供兩個 SwiftUI view 共用。
- [x] 執行 `swift test --package-path Core --filter AgentQuotaTests`，確認所有固定時間案例通過。

### Task 3 — session、帳號與配額群組隔離

**程式** `App/Sources/LmuxUI/AgentTelemetryStore.swift`、`App/Sources/LmuxUI/Agent.swift`、`App/Sources/LmuxUI/AgentQuotaStore.swift`（新增，限綁定與快取）。**測試** `App/Sources/lmux-apptest/StatusLineTelemetryTests.swift`。

- [x] 擴充 `--statusline`。以兩個 Claude session 驗 session-only 用量。用可核對的身分 fixture 驗同帳號同群組可共用、不同供應商或群組不會互讀、群組不明時留空。再測登出、pane 關閉、換帳號、換供應商，以及 `clearStatus` 留下同一 session ID 或 A → B → A 後才收到前一綁定的回報。新綁定應維持無資料直到收到有效的新回報，其他仍有有效綁定的 tab 保留自己的資料。同一共享配額收到亂序、重複回報或重置後的上一窗口回報時，畫面保留最新有效窗口。
- [x] 經正式 Claude socket 送只有重置時間、只有比例和已到期的回報，確認映射、store 與投影都保留各欄位的語意。更新 `mapRateWindow` 以獨立驗證欄位，讓 `display(for:)` 將已到期的窗口交給 Task 2 投影「等待更新」。
- [x] 在共用的配額寫入邊界核對 pane 仍存在、供應商、session 和目前綁定的有效期間。共用回報以供應商、已核對帳號、群組與週期定位。收到切換、登出或關閉訊號時使舊綁定失效，拒絕無法證明屬於有效期間的回報。Claude 先驗證 bridge 啟動時記錄的 `sent_ns` 能否和綁定起點比較，socket 收件時間不足以判定舊回報。同一配額依已驗證的窗口及回報順序更新，重複回報保持相同結果，欄位各自保留來源。已辨識的 session 單一配額可留在 session。帳號、群組或回報順序無法核對時，跨 tab 快取維持停用。範例 fixture 只驗證隔離規則，真實來源在 Task 4 另驗。畫面一律從 `display(for:)` 取得符合綁定的回報。
- [x] 執行 `App/scripts/apptest.sh --statusline`。確認原本 Claude bridge 和 context 測試仍通過。

### Task 4 — Codex 每週配額接入增量解析

**程式** `Core/Sources/LmuxTranscript/CodexRollout.swift`、`App/Sources/LmuxUI/MessageActions.swift`、`App/Sources/LmuxUI/Titles.swift`。**測試** `Core/Tests/LmuxTranscriptTests/AgentTelemetryTests.swift`、`App/Sources/lmux-apptest/StatusLineTelemetryTests.swift`。

- [x] 用本機 Codex 版本和已授權 rollout 樣本核對欄位位置、時間單位、七天窗口與群組 ID，檢查 `token_count` 中配額與 `info` 是否可各自出現。以所需的欄位形狀、型別和關係重建合成 fixture，替換 ID 與時間，排除真實路徑、提示詞、工具內容、憑證及使用者或 repo 資料。這個分支可接收共享 App Server 的 Hook，目前沒有 lmux 可用來查詢配額的既有 RPC 連線。以 rollout 做首版資料路徑。無可驗證欄位時回報證據缺口，保留「無資料」，真實來源接入維持待驗證。
- [x] 以增量追加測試覆蓋七天窗口在不同欄位位置、只有非七天窗口、窗口欄位缺失、不同 `limit_id` 及配額出現在沒有 token `info` 的事件。在 App harness 經 `scheduleTelemetryRefresh` 觸發 `refreshTurns`。測改綁或關閉 pane 時在途的舊讀取、改綁後同一路徑只追加非配額事件再讀取，以及新回報後晚到的標題讀取。各案例驗證舊配額無法重新出現，新 session 的有效配額仍可更新。確認舊檔仍提供原有 token 和工具資料。
- [x] 讓 `CodexRollout` 增量保存可核對的配額群組、session 歸屬與原始回報位置或順序。`limit_id` 用於辨識配額群組。跨 tab 顯示還需獨立核對帳號與目前綁定的群組。`refreshTurns` 與 `loadTurns` 經 `apply` 接入時都要核對路徑、`telemetryGeneration`、pane 仍存在、session 與回報是否晚於該綁定的有效起點。讀取舊記錄或重新解析本身無法產生新的有效配額。`Titles.swift` 的直接讀取仍可更新標題與既有遙測，配額交由受上述檢查的路徑處理，且標題更新要保留已接受的配額。若基線已有可用且身分可核對的 App Server 連線，再驗證其備援與斷線行為。維持事件驅動。
- [x] 執行 `swift test --package-path Core --filter 'AgentTelemetryTests|CodexRolloutTests'` 和 `App/scripts/apptest.sh --statusline`，確認增量和靜態解析的配額與既有 token 結果一致。

### Task 5 — 子 agent 活動與可歸屬的用量

**程式** `Core/Sources/LmuxHooks/AgentState.swift`、`Core/Sources/LmuxHooks/HookEvent.swift`、`App/Sources/LmuxUI/AgentTelemetryStore.swift`。**測試** `Core/Tests/LmuxHooksTests/BackgroundSubagentTests.swift`、`App/Sources/lmux-apptest/StatusLineTelemetryTests.swift`。

- [x] 用同名但不同 ID 的兩個子 agent 測固定與持續的耗時、只計進行中、開始或結束時間各自缺失、部分 token，以及僅有主回合總量時子 agent 欄位缺值。驗證重複停止或 token 回報、Stop 先於 Start、舊背景清單晚於較新的 Stop、只有總數的來源，以及父 session 改綁後重用同一子 agent ID。完成項目超過容量時，驗證保留最近的完成項目及所有仍在跑的項目。
- [x] 沿用 `PaneAgent.activeSubagents` 的生命週期與背景清單校正。個別記錄需歸屬到目前的父 session 和子 agent ID，開始、結束、輸入與輸出 token 各自可缺。以可核對的事件順序更新 HUD。延遲的 Start 或背景清單不會復活已確認完成的項目，重複回報不會重複計量。已完成項目按最近保留並限制容量。只有總數的來源提供已知總數，個別清單維持空白。由 `display(for:)` 提供共用摘要。
- [x] 執行 `swift test --package-path Core --filter 'BackgroundSubagentTests|EventParsingTests'` 和 `App/scripts/apptest.sh --statusline`。

### Task 6 — 共用 HUD 資料來源與時鐘

**程式** `App/Sources/LmuxUI/Controller.swift`、`App/Sources/LmuxUI/RootView.swift`、`App/Sources/LmuxUI/AgentHUDSource.swift`（新增）。**測試** `App/Sources/lmux-apptest/StatusLineTelemetryTests.swift`。

- [x] 以固定時間測兩個 tab、兩個 workspace、僅預覽的 workspace、終端機最後關閉及 Inspector 焦點。用兩個測試訂閱者驗證同一次 tick 收到相同的 `now`。在 `TranscriptCache` 的 `snapshot` 和 `codexSnapshot` 讀取入口計次，以便偵測沒有新位元組的讀取，並沿用程序啟動邊界的測試計數。先觸發真正事件證明計數有效，再驗證只有 tick 時計數不變。若 Task 4 使用既有 App Server，對其訊息傳送做相同檢查。
- [x] 以選取 workspace 的中央終端機作來源。優先用 `focusedPane` 的終端機。焦點移到 Inspector 時保留原來源。中央聚焦到預覽時，沿用仍可見的終端機來源，其次取目前畫面中第一個可見的終端機。驗證預覽旁仍有終端機、同分割區的終端機被預覽 tab 蓋住，以及預覽放大後畫面沒有終端機。無可見來源時回傳空狀態。每個視窗由單一時鐘提供 `now`。沿用 `Controller.windowShown` 與 `RootView` 的實際 host 顯示狀態，只有目前顯示且需要更新的耗時或倒數才維持 tick。Footer 依目前寬度回報可見欄位，Inspector 依實際顯示的分頁回報需求，包含 Ask 回到 Trace 的情況。畫面恢復可見時以當前時間重新投影，資料擷取沿用事件路徑。
- [x] 主 agent 耗時使用現有可核對的 turn 啟動訊號或產品提供的開始時間。狀態切換及子 agent 進出時保留同一次活動的起點。活動結束後停止推進，下一次活動使用新的起點，缺少開始時間時顯示「無資料」。`Pane.stateChangedAt` 留給原有狀態語意。
- [x] 執行 `App/scripts/apptest.sh --statusline`，用固定時間驗證視窗隱藏或被遮蔽、Footer 時間欄收起且 Trace 關閉、Trace 切換，以及恢復顯示。剩餘最後一個倒數到期時先發布「等待更新」，再停止計時。恢復可見立即使用當前時間，包括隱藏期間已過期的倒數。

### Task 7 — 底部狀態列版面

**程式** `App/Sources/LmuxUI/WindowFooterView.swift`、`App/Sources/LmuxUI/RootView.swift`。**測試** `App/Sources/lmux-apptest/AgentHUDUITests.swift`（新增）。

- [x] 加入 `layout` 案例，掛載正式視窗並逐步縮窗。檢查狀態、耗時、模型、進行中的子 agent 數、Context 與用量摘要的順序，以及 Git、用量、子 agent 與 Context、耗時的收起順序。驗證 Inspector 控制保留，並以渲染或可供測試讀取的字級值驗證主要 16 pt、狀態 15 pt、次要 14 pt。
- [x] 依設計由寬到窄依序收起 Git、用量、子 agent 與 Context、耗時。狀態和模型維持原字級，模型可截短。對照 `c94c44c` 的用量摘要，改用 Task 6 的視窗資料來源和時鐘，Git 摘要仍從既有背景服務讀取。
- [x] 在 600 pt 最小視窗仍能開啟 Trace。若現有欄寬無法容納已開啟的 Trace，暫時縮減左側欄實際寬度，使 Trace 達到原有最小寬度並保留中央區的空間。放寬視窗或離開 Trace 後恢復以使用者原本的欄寬配置計算。
- [x] 將 `layout` 測試入口直接掛在既有 `--statusline` suite，執行 `App/scripts/apptest.sh --statusline`。保留後續由 Task 9 驗證縮窗後 Inspector 仍可看見完整資料。

### Task 8 — Inspector 執行記錄版面

**程式** `App/Sources/LmuxUI/RightInspectorView.swift`、`App/Sources/LmuxUI/InspectorTraceView.swift`、`App/Sources/LmuxUI/Controller.swift`。**測試** `App/Sources/lmux-apptest/AgentHUDUITests.swift`。

- [x] 擴充 `--statusline`，掛載執行記錄並驗證目前活動、子 agent、用量、Context 與 token、工具記錄的順序及空狀態。以固定時間及兩組不同資料驗證 Claude 兩列和 Codex 每週一列的比例與倒數，Antigravity 兩列的比例和倒數都顯示「無資料」。另驗證一列到期顯示「等待更新」，另一列仍有效。檢查完成與執行中的子 agent 各自顯示狀態、耗時及可歸屬 token，只有主回合總量時個別 token 顯示「無資料」。既有快取 token、估計成本及可取得的工具結果仍可見。
- [x] 對照 `dd9f47e` 的用量顯示，使用 Task 6 的共用來源與 `now` 接到 Trace view，沿用 Task 2 的比例、缺值、到期與倒數投影。提供可取得鍵盤焦點的 Trace 內容，讓 `ensureFocus()` 保留目前可見 Trace 裡的第一回應者。切走或隱藏時走既有焦點回復流程，中央 tab 選取與其他 Inspector 分頁的鍵盤路由照原有行為。
- [x] 執行 `App/scripts/apptest.sh` 的 `--statusline`、`--liquid-glass-workbench`、`--inspector-ask` 和 `--inspector-terminal` 專項。確認 Trace 使用目前視窗的資料來源，Ask 和右側終端機仍可取得焦點及按原路徑操作。

### Task 9 — 視窗整合驗收與回歸

**測試** `App/Sources/lmux-apptest/AgentHUDUITests.swift`、`App/Sources/lmux-apptest/StatusLineTelemetryTests.swift`。**規格** `features/agent-hud.feature`。

- [x] 在 `--statusline` 使用正式 `RootView` 和視窗操作，走選 tab、切 workspace、開 Inspector、將鍵盤焦點交給 Inspector 和恢復的路徑。兩個 fixture tab 使用不同工具名稱、活動狀態和同帳號不同配額群組的比例及重置時間。驗證 Footer 與 Trace 隨選取一致切換。從 tab B 以正式輸入操作移入 Trace，確認 dispatch 結束後第一回應者確實在 Inspector，Trace 仍顯示 B 的活動和工具記錄。離開或收起 Trace 後確認焦點回到原本的 tab B。切到僅預覽的 workspace 時檢查空狀態。
- [x] 在正式最小窗寬（目前 600 pt）分別以預設和最大左側欄寬開啟 Trace。檢查 Footer 的狀態與模型字級固定、Inspector 實際可見、可用鍵盤移入並捲到配額。再把視窗放寬，驗證原有欄寬配置恢復。
- [x] 驗證同一個子 agent 完成前後，Footer 的進行中數量由 2 變成 1。讓 Footer 和 Trace 同時可見，在沒有新事件的情況下推進固定時間。檢查兩處倒數減少相同秒數，進行中與完成項目的耗時分別更新和保持固定，且兩種 transcript 讀取與程序啟動計數維持不變。再讓視窗不可見、切 Inspector 分頁或縮到最後一個計時欄位不可見，驗證實際掛載的 HUD 暫停更新。恢復後立即顯示當前耗時與到期狀態。另以無子 agent 的回合驗證 Footer 主 agent 耗時、停止及新回合重算。
- [x] 執行 `App/scripts/apptest.sh --statusline`，再在 apply 收尾跑完整 `App/scripts/apptest.sh`。縮窗與鍵盤操作已由掛載的離屏視窗驗收。verify 可用可見視窗抽查長模型名稱，再跑 `swift test --package-path Core`、完整 `App/scripts/apptest.sh`，記錄退出碼與分開核對的基線失敗。
- [x] 對通過的 Gherkin 情境補 `@covered-by` 與對應測試的 `@scenario:`。驗證 `features/agent-hud.feature` lint 及本 change 的 `status.yaml`，記錄無法用真實來源驗收的項目。

## 場景對照

| Gherkin 場景 | 驗證任務 |
| --- | --- |
| 在窄視窗保持主要資訊可讀 | 7、9，App `layout` |
| 切換終端機 tab 時顯示對應的活動 | 9，App 正式 tab 切換 |
| 根據 agent 顯示用量週期 | 2、4、8，兩個產品的投影與實際資料路徑 |
| Antigravity 首版顯示沒有可用配額資料 | 2、8，兩列缺值 |
| 重置時間已到但近期用量尚未回報 | 2，固定時間到期與下一份回報 |
| 用量資料或重置時間缺失 | 2，獨立缺值與明確 0% |
| 同帳號的不同配額群組各自顯示用量 | 3、9，快取隔離與 App 切換 |
| 無法核對帳號時用量限於回報的 session | 3，status line session-only |
| 無法辨識目前的配額群組 | 3、4，多群組且無可核對的選取 |
| 依子 agent 顯示狀態、耗時和 token | 5、8、9，生命週期、Trace 耗時和 Footer 進行中數量 |
| 子 agent 的用量只有主回合的總量 | 5、8，主回合總量與缺值顯示 |
| 等待新事件時倒數從既有資料更新 | 2、5、6、9，畫面投影、tick 的 I/O 計數及兩處同步更新 |
| 切換帳號後等待新帳號的用量 | 3，綁定失效後等新回報 |
| 重新綁定後收到舊 session 的用量 | 3、4，延遲回報和舊讀取結果 |
| 操作 Inspector 時仍可查看來源 tab | 6、9，App 實際焦點路徑 |

## 補充審查

依使用者確認的四個角度，對照九項任務與 proposal、design、15 個 Gherkin 情境，含場景大綱的兩個例子。

| 角度 | 已納入計畫 |
| --- | --- |
| 整合 | 拆開 Claude 移植和 HUD 顯示驗收，保留 transcript 備援。涵蓋 Codex transcript 與標題兩條讀取路徑，以及既有 Inspector 分頁回歸。 |
| 測試覆蓋 | 明列 Footer 子 agent 數量和耗時、Trace 欄位與實際第一回應者的斷言。完整 App 與 Core 驗證留在收尾。 |
| 資料隔離 | 加入重用 ID、同檔重讀、亂序、舊週期、關閉時在途結果與合成 fixture。共享配額要先核對真實身分來源。 |
| 效能與操作體驗 | 依可見欄位控制時鐘，測兩條讀取路徑與實際視窗的零額外 I/O。最小窗寬也能操作 Trace。 |

## Apply 驗證

- 完整 Core 測試與使用獨立暫存目錄的完整 App 回歸均以狀態碼 0 結束。
- 完整 App 回歸包含 HUD 專項 49 項、Antigravity 74 項、Inspector Ask 111 項，以及 Inspector Terminal lifecycle 16 項，均全數通過。
- 15 個 Gherkin 情境均連到可執行測試。功能 lint 無錯誤，Swift 測試檔路徑的辨識警告可由實際測試結果核對。
- Codex 本機 rollout 已確認每週配額欄位。真實來源以已核對的 session 為範圍，同帳號的群組隔離以合成 fixture 驗證。Antigravity 首版顯示「無資料」。
