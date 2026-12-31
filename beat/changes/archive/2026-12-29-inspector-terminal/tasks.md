# 右側 Inspector 終端機實作計畫

> 執行時使用 `/beat:apply inspector-terminal`。以核取方塊追蹤每項任務。

**目標** 讓每個 workspace 能在右側 Inspector 開啟、收合和恢復一個 shell，讓中央已折行的路徑在收合後可以點擊開預覽。

**架構** 以 workspace 持有右側終端機的生命週期。現有 AppKit `SurfaceView` 渲染 shell，SwiftUI 管理 Inspector 的分頁與按鈕，中央 `SplitNode` 保有原本的鍵盤焦點候選與版面樹。

**技術** Swift、AppKit、SwiftUI、libghostty、`lmux-apptest`。

## Quality Principles

**Testing:** Tests verify behavior (return values, state changes, responses), not wiring.
If the main assertion is `toHaveBeenCalledWith`, rewrite to assert on the function's output.

**Code:** No single new file exceeds ~300 lines. If it grows past that, split into focused sub-modules.

在 `feat/inspector-terminal` 工作樹執行。此工作樹尚無 GhosttyKit，第一次編譯前依 `App/README.md` 執行 `scripts/bootstrap.sh`。每項任務用指定的驗證方式先看見失敗，實作後再重跑。每項程式變更以約 200 行、最多三個程式檔為目標。驗收測試依互動、焦點與預覽各自放置；共享 fixture 留在測試入口檔。所有任務完畢後統一跑 App 回歸測試。

### Task 1 — 先驗證 Ghostty 重新排版

**檔案** `App/Sources/lmux-apptest/InspectorTerminalTests.swift`（新增）、`App/Sources/lmux-apptest/main.swift`、`App/scripts/apptest.sh`。

- [x] 以 `App/scripts/apptest.sh --inspector-terminal` 跑全部已登記案例，或接 case 名稱只跑指定案例。腳本為每個案例建立隔離目錄，再呼叫 `lmux-apptest --inspector-terminal <case>`。用固定尺寸的離屏 `NSWindow` 和正式 `RootView`，透過 AppKit 送互動事件，等待 layout、view 掛載或 PTY 輸出達到測試條件。右側的互動測試用隔離 shell，中央在需要測試輸出時可沿用 `sink.sh`。
- [x] 先登記 `reflow`。建立長度介於展開與收合欄寬間的普通路徑，經中央 PTY 輸出一次。以現有 Inspector 的收合動作觸發 resize，對照 `SurfaceView.viewportRows()` 的實際列，驗證同一份輸出從跨行變成一行。
- [x] 執行 `App/scripts/apptest.sh --inspector-terminal reflow`，並以 `App/scripts/apptest.sh --inspector-terminal unknown` 檢查未知 ID 回傳非零。若 `reflow` 在乾淨基線失敗，先定位尺寸傳遞或終端機重排的原因。核心驗收維持待通過，超出本變更範圍的修正先回報。

### Task 2 — 備援工作目錄

**程式** `App/Sources/LmuxUI/Model.swift`、`App/Sources/LmuxUI/Controller.swift`、`App/Sources/LmuxUI/Persistence.swift`。**測試** `App/Sources/lmux-apptest/InspectorTerminalTests.swift`。

- [x] 登記 `directory`。用兩個暫存資料夾測試有效的中央終端機目錄優先、中央無有效目錄時改用 workspace 起始目錄，以及讀取舊版 layout 時的備援。已刪除目錄走相同備援。
- [x] 讓 workspace 保留新建時解析出的起始路徑。於 `LayoutFile.WorkspaceState` 以可選欄位儲存，舊檔可用還原後第一個有效的終端機目錄，接著沿用既有 Ghostty 設定或 shell 預設目錄。解析確認路徑為有效目錄後才提供給 `SurfaceOptions.workingDirectory`。這個欄位只保存路徑。
- [x] 執行 `App/scripts/apptest.sh --inspector-terminal directory`。後續的 `launch` 再以真實 `pwd` 驗收開啟流程。

### Task 3 — workspace 持有右側 shell

**程式** `App/Sources/LmuxUI/InspectorTerminal.swift`（新增）、`App/Sources/LmuxUI/Model.swift`、`App/Sources/LmuxUI/Controller.swift`。**測試** `App/Sources/lmux-apptest/InspectorTerminalTests.swift`。

- [x] 登記 `ownership`。用兩個 workspace 測試重複開啟只沿用一個 shell、不同 workspace 的輸出彼此獨立、關閉或退出會釋放原 surface。模擬已替換 shell 的舊 close callback 與非作用中 workspace 的 close callback，以 surface 身分檢查只處理擁有它的工作階段。
- [x] 讓 `Workspace` 持有可觀察的可選 `SurfaceView`。由 `InspectorTerminal.swift` 使用既有 `GhosttyRuntime`、`SurfaceOptions` 建立 shell，並在真正結束時透過 `SurfaceView.close()` 釋放。右側 surface 留在中央分割樹、tab 清單、CLI 與 shell 還原索引之外。
- [x] 讓 runtime close callback 與明確關閉共用以 surface 身分定位的關閉入口。將 `closeWorkspace` 和 `shutdown` 接到右側 shell 的清理。用原 surface 身分核對所有延遲事件，沿用現有前景程序終止行為，避免 workspace 或 App 結束後殘留程序。
- [x] 執行 `App/scripts/apptest.sh --inspector-terminal ownership`。檢查實際 shell 輸出、surface 釋放，以及中央分割樹的內容。

### Task 4 — 在 Inspector 掛載互動終端機

**程式** `App/Sources/LmuxUI/RightInspectorView.swift`、`App/Sources/LmuxUI/InspectorTerminalView.swift`（新增）、`App/Sources/LmuxUI/Model.swift`。**測試** `App/Sources/lmux-apptest/InspectorTerminalInteractionTests.swift`（新增）、案例登記檔。

- [x] 登記 `launch`、`workspace`、`lifecycle`。從真正的 Inspector 按鈕開啟終端機，對中央執行 `cd` 並等候實際目錄回報，另以不回報目錄的 fixture 驗證備援，兩條路都在掛載的右側 shell 取得 `pwd`。確認中央 tab 數量不變。此任務可用直接送到已掛載 surface 的輸入確認 shell 正常，下一任務再驗證視窗送鍵。
- [x] 覆蓋可見的 A → 未開啟右側終端機的 B → 從按鈕開啟 B → 返回 A，確認 A 的記號與 shell 狀態。另從右側按鈕關閉，確認出現開啟入口，重新開啟後可執行指令且找不到舊輸出。
- [x] 新增 `InspectorTab.terminal` 與開啟、關閉按鈕。用 `NSViewRepresentable` 提供 AppKit 容器，掛載 workspace 持有的 surface。容器拆卸只移除仍屬於該容器的 surface，避免拆掉後續容器已掛載的同一個 view。確認切換分頁與 workspace 時原本的 shell 繼續執行。
- [x] Ask 暫時顯示時保留原 live shell。沿用上一個非 Ask 分頁的回復流程，前一頁是「終端機」時回到該分頁。還原 layout 可顯示「終端機」的開啟入口。
- [x] 執行 `App/scripts/apptest.sh --inspector-terminal launch`、`workspace`、`lifecycle` 三個指定案例與 `App/scripts/apptest.sh --inspector-ask`。

### Task 5 — 收合時交還寬度與焦點

**程式** `App/Sources/LmuxUI/Controller.swift`、`App/Sources/LmuxUI/RootView.swift`、`App/Sources/LmuxUI/AskControl.swift`。**測試** `App/Sources/lmux-apptest/InspectorTerminalFocusTests.swift`（新增）、案例登記檔。

- [x] 登記 `collapse`。由兩個中央終端機中非預設的那一個開啟右側 shell。從右側發送第一次 `⌥⌘B`，確認中央的實際 frame 變寬，且原本的中央終端機收到 AppKit 路由的鍵盤輸入。用檔案握手控制右側 shell，在 Inspector 隱藏後放行，等它輸出並回報確認，再從中央按第二次 `⌥⌘B`，確認回到「終端機」分頁且看到前後標記。
- [x] 依 Root 實際排版、選取的 workspace、分頁及 surface 是否已掛載，統一更新遮蔽與鍵盤焦點。讓 `ensureFocus()` 保留符合這些條件的右側第一回應者，中央仍以原本 `focusedPane` 為收合時的焦點目標。開始 shell 或明確選擇終端機分頁時，等 view 掛載後再給焦點。作業前重查當前顯示狀態與 surface 身分，避免延遲工作搶走焦點。
- [x] 以 `launch-focus` 驗證開啟後可立即送鍵。右側終端機持有鍵盤焦點時，Ask 維持待確認，使用者可自行切入 Ask 分頁。以 `collapse` 驗證窄視窗隱藏 Inspector 時右側指令照常進行，放寬後可查看輸出。
- [x] 執行 `App/scripts/apptest.sh --inspector-terminal collapse`、`App/scripts/apptest.sh --inspector-terminal launch-focus` 及 `App/scripts/apptest.sh --liquid-glass-workbench`、`App/scripts/apptest.sh --inspector-ask`。

### Task 6 — 關閉快捷鍵辨識右側終端機

**程式** `App/Sources/LmuxUI/Menu.swift`、`App/Sources/LmuxUI/InspectorTerminal.swift`。**測試** `App/Sources/lmux-apptest/InspectorTerminalInteractionTests.swift`。

- [x] 在 `lifecycle` 增加右側有焦點時觸發既有「Close Pane」的案例，檢查中央窗格和 workspace 都保留。確認右側關閉後可再次開啟，且焦點仍可正常操作。
- [x] 讓現有「Close Pane」在有可見且已持有焦點的 Inspector 終端機時，把關閉請求交給該終端機。與按鈕共用關閉入口，沿用現有對執行中工作的確認語意。其餘鍵盤焦點沿用原本的中央關閉流程。
- [x] 執行 `App/scripts/apptest.sh --inspector-terminal ownership` 中的關閉與重開驗收。

### Task 7 — 從原始長路徑開啟即時預覽

**檔案** `App/Sources/lmux-apptest/InspectorTerminalPreviewTests.swift`（新增）、`App/Sources/lmux-apptest/InspectorTerminalTests.swift`。App 層的尺寸傳遞若需要修正，以 `App/Sources/LmuxUI/RootView.swift` 為入口。

- [x] 登記 `preview`。沿用 `reflow` 的 fixture，從中央 PTY 印出一次普通的本機 Markdown 路徑，避免命令回顯形成第二份路徑。開啟右側有狀態的 shell 並收起 Inspector，等終端機格線更新，檢查原本的輸出位於同一列。
- [x] 根據收合後的真實 terminal cell 定位，以 `SurfaceView` 的滑鼠事件送出 ⌘-click。測試只透過 `openMenuTestHook` 選擇「在右側欄即時預覽」。驗證選單拿到完整路徑，Inspector 重新可見、選中即時預覽並渲染正確檔案。點回「終端機」分頁後執行新指令，確認能讀取預覽前設定的 shell 變數以及原本的輸出。
- [x] 執行 `App/scripts/apptest.sh --inspector-terminal preview` 與 `App/scripts/apptest.sh --preview`。手動驗收一次使用者尺寸的視窗，檢查可見最窄寬度下「終端機」、開啟和關閉操作仍可辨識並能以鍵盤操作。若原始路徑仍無法重新排成一行或無法點開，此驗收維持失敗，並回報實際驗證結果。

## 場景對照

| Gherkin 場景 | App 案例 |
| --- | --- |
| 從目前中央終端機的工作目錄開啟右側 shell | `launch` 的中央 CWD 回報案例、`launch-focus` 的鍵盤輸入 |
| 中央終端機未回報目錄時從 workspace 的工作目錄開始 | `launch` 的備援目錄案例 |
| 由右側終端機收合後，鍵盤回到中央且右側指令繼續執行 | `collapse` |
| 收合後可點擊中央已印出的折行路徑並在右側預覽 | `preview` |
| 切換 workspace 時各自保留右側 shell | `workspace` |
| 明確關閉右側終端機後可以開啟新的 shell | `lifecycle` |

## 收尾驗證

各情境實際通過後才加入 `@covered-by`，並在對應測試檔加上完整的 `@scenario:` 名稱。在 `/beat:apply` 跑完整 `App/scripts/apptest.sh`，確認預設測試入口執行所有已登記案例。在 `/beat:verify` 跑 App 與 `swift test --package-path Core`。記錄本變更結果與既有基線失敗。

## 實作驗證紀錄

離屏 App 測試包含 `reflow`、`directory`、`ownership`、`launch`、`workspace`、`lifecycle`、`collapse`、`launch-focus` 和 `preview`。已從 Inspector 按鈕開啟真實 shell，透過 `pwd` 驗證工作目錄。舊版 layout 的第一個窗格目錄失效時，會採用下一個有效的已還原終端機目錄。

視窗事件已驗證收合前後的鍵盤路由，以及窄視窗暫時隱藏期間 shell 持續輸出。Ask 自動覆蓋右側 shell 時會先把鍵盤交回中央，回到「終端機」分頁後保留原 shell。長路徑案例確認同一份 PTY 輸出重排後可以點擊並顯示 Markdown，切回「終端機」時也保留 shell 變數和輸出。

在 624 pt 寬的可見視窗，將右側欄調到 240 pt 下限後，「終端機」、「開啟終端機」與「關閉終端機」均完整顯示。`⌃⌘T` 可從其他分頁開啟並聚焦右側 shell，`⌘W` 可在右側取得焦點時關閉它。可見視窗也確認右側能執行 `pwd`，中央 workspace 保留。

在前次 `--attention` 測得 1.16% 後，這輪完整 App 回歸同一項測得 0.57%，通過 1% 門檻。這輪 `launch` 在目錄變更觸發 Inspector 更新期間遺失滑鼠點擊。測試改在更新完成後送出點擊，連續十次通過，每次 13/13。

獨立回歸通過 Inspector Ask 109/109、Workbench 55/55、Preview 153/153 和 Preview 還原 7/7。

第二輪完整 App 回歸中，九個 Inspector 專項案例共 95 項全數通過，`--attention` 閒置 CPU 為 0.32%。完整回歸退出碼為 1，失敗項目為 Liquid Glass 標題列雙擊改名、四項 OSC 7501 agent 狀態檢查，以及偵測到 `lmux-trust-*` 目錄的暫存檔檢查。先前回歸紀錄也曾出現這三類失敗。

以獨立 `TMPDIR` 重跑完整 `App/scripts/apptest.sh`，退出碼為 0。九個 Inspector 案例共 95 項通過，Liquid Glass 86/86、Workbench 55/55 和 Inspector Ask 109/109 通過。三列執行中時閒置 CPU 為 0.29%。先前失敗的四項 OSC 7501 檢查和暫存目錄清理檢查也通過，Beat 進入 `verify`。
