---
change: osc7501-agent-status
date: 2026-12-10
sha: 3a0ef76
mode: incremental
round: 4
base: 4be811d
findings:
  - { id: F1, severity: CRITICAL, dimension: 3, scenario: "Claude 主回合完成後仍有背景子 agent", file: "App/Sources/LmuxUI/Agent.swift:1060", fix: "協調未收到開始 hook 的回合與晚到的背景 Stop，確保最後一個背景工作結束時只發布一次完成。", status: fixed }
  - { id: F2, severity: CRITICAL, dimension: 3, scenario: "agent 在退出前送出的結尾回報仍可完成回合", file: "App/Sources/LmuxUI/Agent.swift:1360", fix: "即使缺少開始 hook 和 Stop，也須在退出時發布有效的暫存完成，並辨識確實啟動該程序且收回前景的互動 shell。", status: fixed }
  - { id: F3, severity: CRITICAL, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:139", fix: "在 clear 與退出後保留原執行與互動 shell 的身分，阻止晚到 SessionEnd 或結尾回報改寫接手程序。", status: fixed }
  - { id: F4, severity: CRITICAL, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1249", fix: "讓仍在前景的同一原生執行在 SessionEnd 之後送出的有效 OSC clear 取消暫存完成。", status: fixed }
  - { id: F5, severity: CRITICAL, dimension: 3, scenario: "未回報進行中仍可辨認第二次核准", file: "App/Sources/LmuxUI/Agent.swift:947", fix: "讓第二個獨立核准請求發出 lmux wait 可觀察的狀態事件。", status: fixed }
  - { id: F6, severity: CRITICAL, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1050", fix: "保留已暫存的 OSC 完成跨越晚到的用量限制 StopFailure，解除限制後發布一次。", status: fixed }
  - { id: F7, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:959", fix: "Antigravity 的 hook 回報 fullyIdle 為 false 後，保留背景工作狀態直到收到對應的解除訊號。", status: fixed }
  - { id: F8, severity: WARNING, dimension: 1B, scenario: "Antigravity 回報正在等待使用者", file: "App/Sources/lmux-apptest/NativeProgram.test.swift:18", fix: "使用實際 Antigravity CLI 的預設設定驗證核准等待與恢復。", status: fixed, reach: reachable }
  - { id: F9, severity: WARNING, dimension: 1B, scenario: "hook 和回報描述同一次狀態轉換", file: "App/Sources/lmux-apptest/NativeProgram.test.swift:552", fix: "第一次 Stop 到達前先取得 OSC 發布的基本通知，再驗證補入文字保留 ID、時間、已讀狀態與桌面通知筆數。", status: fixed, reach: reachable }
  - { id: F10, severity: WARNING, dimension: 1B, scenario: "前一次核准的晚到 hook 不會改寫下一次等待", file: "App/Sources/lmux-apptest/NativeProgram.test.swift:218", fix: "補上前一筆核准 hook 在第二次等待開始後才首次送達的測試。", status: fixed, reach: reachable }
  - { id: F11, severity: WARNING, dimension: 1B, scenario: "未回報進行中仍可辨認第二次核准", file: "App/Sources/lmux-apptest/NativeProgram.test.swift:232", fix: "先送第二次相同的 blocked OSC，再送不同 request ID 的 hook，並驗證第二筆通知與 CLI wait。", status: fixed, reach: reachable }
  - { id: F12, severity: WARNING, dimension: 5C, scenario: "", file: "App/README.md:89", fix: "更新 App 模組文件，說明 PTY 狀態回報、前景程序群組與既有 hook 路徑的分工。", status: fixed, reach: reachable }
  - { id: F13, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:734", fix: "在 Clear Status 操作時一併清除 native 回報的去重和事件配對資料。", status: fixed, reach: reachable }
  - { id: F14, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1083", fix: "配對 OSC error 與 StopFailure，讓兩種到達順序都只對同一失敗回合發出一筆通知。", status: fixed, reach: reachable }
  - { id: F15, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Rewind.swift:144", fix: "讓選取位置的標題查找與選單解析使用同一個作用中的 Rewind 區塊。", status: fixed, reach: reachable }
  - { id: F16, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1147", fix: "讓畫面 fallback 和 OSC 共用可辨識的新回合邊界，並驗證 lmux send 觸發的畫面先到順序。", status: fixed, reach: reachable }
  - { id: F17, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/SessionCommandDockLayoutTests.swift:335", fix: "確認淺色模式切換後 canvas 的 paneGap 與顏色 token 符合測試預期。", status: fixed }
  - { id: F18, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/SessionCommandDockLayoutTests.swift:428", fix: "確認淺色模式切換後標題列與選取狀態的顏色 token 符合測試預期。", status: fixed }
  - { id: F19, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/NewUser.swift:591", fix: "確認 hook 遷移預覽讀取 Ghostty 套用目前主題後的有效 shell 指令。", status: fixed }
  - { id: F20, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/GpuIdle.swift:440", fix: "重現八個從未顯示的 workspace 的閒置 footprint 超出 24 MiB，查明量測或資源保留來源。", status: fixed }
  - { id: F21, severity: CRITICAL, dimension: 2, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1055", fix: "為已取得有效 OSC done 但遺漏 Stop 的回合提供有界的完成路徑，同時保留 hook 已確認的背景工作。", status: fixed }
  - { id: F22, severity: WARNING, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1138", fix: "保留壓縮期間到達的完成回報，並在符合既有規則的壓縮結束事件後發布一次。", status: fixed, reach: reachable }
  - { id: F23, severity: WARNING, dimension: 5C, scenario: "", file: "Core/Sources/LmuxHooks/AgentState.swift:434", fix: "更新 LmuxHooks README，說明 App 如何呼叫 PaneAgent 的用量限制解除 API。", status: fixed, reach: reachable }
  - { id: F24, severity: CRITICAL, dimension: 2, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:202", fix: "接納可配對到同一回合的開始 hook，同時保留時間界線以拒絕前一回合資料。", status: fixed }
  - { id: F25, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/GpuIdle.swift:507", fix: "以原始 GPU 設定驗證六次開關 workspace 的閒置 footprint 在第二次之後符合 8 MiB 增幅門檻。", status: fixed }
  - { id: F26, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/AgentHUDUITests.swift:724", fix: "為 Codex 重新綁定的測試資料在排隊前記錄 hook 收件時間，確認派送延遲超過配對視窗時仍保留同一 OSC 回合。", status: fixed }
---

# OSC 7501 第 4 輪驗證

增量範圍為 `4be811d..3a0ef76`。規格 reviewer 重讀本輪受影響的事件歸屬、退出、清除、用量限制、開始 hook、延遲建立 pane 介面和記憶體檢查。程式碼 reviewer 獨立複查實作和既有的 Dimension 4 發現。能力查詢 parser、Codex 專用路徑及未變更的 CLI 實作沿用先前審查，本輪仍執行完整自動化套件。

| 維度 | 結果 |
| --- | --- |
| 1 · Gherkin 與測試覆蓋 | 18 個場景都有測試對應，本輪未發現缺失的場景測試 |
| 2 · 提案目標 | F24 原始重現已確認修復 |
| 3 · 設計符合度 | F2、F4 重開，F3、F6 的原始重現已確認修復 |
| 4 · 程式碼品質 | F7、F13–F16 仍已修復，審查發現的清除順序併入 F4 |
| 5 · Living docs | F12、F23 的文件仍與本輪變更一致 |

## 重大問題

- **F2 · 退出前的合法完成仍會遺失。** 有 hook session 的 Claude 只用 OSC 開始，`done` 已被接受並暫存，原互動 shell 在未收到開始 hook 或 Stop 時取回前景。退出會強制結束寬限期，完成路徑因缺少開始 hook 和 Stop 而暫緩通知，隨後清理又刪掉可發通知的回合資料。既有退出測試先送 `UserPromptSubmit`，沒有涵蓋這條路徑。另一個例子是 Claude 由內層互動 Bash 啟動，退出時確實由這個 Bash 收回終端，但 shell 掃描選了外層程序，因此拒絕或捨棄合法的結尾回報。參考 `App/Sources/LmuxUI/Agent.swift:1233`、`:1360`、`:1383`、`:1437`、`:1552`、`:1611` 及 `App/Sources/lmux-apptest/NativeProgram.test.swift:307`。
- **F4 · SessionEnd 和 OSC clear 交錯時，已取消的完成仍可能發布。** `done` 先進入暫存，`SessionEnd` 把同一個原生執行移到退出保留資料後，原程序仍在前景時送達合法的 OSC `clear`。清除處理要求仍有 `programApp`，所以丟棄 `clear` 且沒有設定失效時間。原互動 shell 取回前景後，退出處理可發出本應失效的完成通知。參考 `App/Sources/LmuxUI/Agent.swift:413`、`:1249`、`:1552`。


- **F20 · 八個從未顯示的 workspace 超過閒置記憶體門檻。** 原始設定下，physical footprint 從 114.47 增至 141.52 MiB，比 24 MiB 上限多約 3 MiB。閒置時八個 pane 均已釋放 swap chain 和 Metal command queue，隱藏圖層也未留影格。Graphics 帳目回到基線，internal bytes 增加約 29.7 MiB。下一步需定位這些 internal bytes 的配置來源及生命週期。參考 `App/Sources/lmux-apptest/GpuIdle.swift:440`。
- **F26 · 完整 App 套件的 Codex session 接手斷言曾失敗。** 原始執行在已驗證的替代 session 接手同一 OSC 回合時失敗（103/104），以 `--statusline` 單獨重跑通過（104/104）。既有斷言同時檢查綁定、回合身分和開始時間，失敗輸出無法辨識是哪個條件未滿足。保留這筆測試失敗，下一步應讓完整套件失敗時記錄各條件，再確認根因。參考 `App/Sources/lmux-apptest/AgentHUDUITests.swift:724`。

## 既有發現與收斂

F2、F4 的先前重現已有修正，本輪在交錯順序中找到上述兩個仍違反現行規格的 case，沿用原 ID。F3、F6、F24 已針對原始重現確認修正。F24 之外的另一種開始事件時間順序仍缺真實 CLI 證據，這輪沒有據此新增發現。F7、F13–F16 仍已修復，同時確認延遲建立的 pane 在首次顯示前保留終端與 hook 功能。

本輪改動觸及共用的 `Agent.swift`、`Model.swift` 與 `Controller.swift`。如需獨立重讀整個變更，可執行 `/upbeat:verify osc7501-agent-status full`。

## 自動化檢查

- Gherkin 驅動、一般來源，5 個 E2E、13 個行為場景，無修改既有 feature 或 `.orig`。
- Beat schema 和 `lint-features --require-covered-by` 均通過。Schema 檢查另有一項活躍變更數量提醒。
- Core 行為測試 220/220；Test Trust Audit 不適用，本輪測試主體為 Swift，Python 只用於 fixture 和 mock。

- 完整 App 套件 `App/scripts/apptest.sh` 退出 1。OSC 與相關 CLI 檢查 187/187 通過，失敗項目為 F20 與 F26；GPU 階段的 harness 退出訊息屬於 F20 的同一次失敗。
- GPU 階段使用原始設定（55/55 輪採樣，36/37 項通過）。F25 的第二次到第六次關閉後 footprint 為 128.1 → 117.1 MiB，符合最多增加 8 MiB 的門檻，本輪將 F25 標記為已驗證。這次結果無法解釋歷史上的間歇性波動。
- `App/scripts/apptest.sh --statusline` 單獨重跑退出 0，104/104 通過。
- `App/scripts/e2etest.sh` 三組 Claude CLI 端對端檢查為 11/11、13/13、63/63。另以 `--native-working-indicator`、`--working-indicator` 驗證真實 Claude CLI 的原生與 fallback 狀態，各 7/7。以 `App/scripts/apptest.sh --agy-native` 驗證真實 Antigravity CLI 經 OSC 回報核准等待、執行中與完成，6/6。上述 CLI 測試均退出 0。
- 原始輸出位於 `/tmp/osc7501-r4.p2bUPo/`。

## 結論

本輪有 4 項未結案的 CRITICAL（F2、F4、F20、F26）及 0 項 WARNING，驗證未通過。第 4 輪仍出現 CRITICAL，先處理本輪已確認的問題，後續把 OSC 生命週期、記憶體與測試穩定性拆為範圍較小的變更。

## 第 4 輪修復紀錄

- **F2、F4 已修復。** 由原始互動 shell 取回前景且確認原 reporter 已退出後，補發仍待處理的有效完成通知。巢狀 shell 以最接近並位於 reporter 程序群組外的原 shell 為準。`SessionEnd` 後仍持有前景的原 reporter 可以透過 OSC `clear` 取消未發布的結果。修補前重現這些失敗，修補後 `--agents` 和完整 App 的相同案例都通過。提交 `4512a37`。
- **F20 保持開啟。** 背景工作區與還原的終端先啟動 PTY，等首次顯示才建立 Metal 資源。修補前八個 pane 會在建立時配置八個 command queue，原門檻測得 +27.2 MiB。修補後，完整套件在建立、收到輸出及同步 `CALayer.display()` 時都未分配 swap chain 或 command queue，未保留影格，閒置 footprint 仍增加 29.1 MiB（112.92 → 142.05 MiB，門檻為 24 MiB）。提交 `43bfc09`。
- **F20 配置追蹤。** 開啟 Malloc Stack Logging 的診斷執行中，Ghostty 建立八個終端後有約 4.23 MiB 的存活配置，其中 Oniguruma 約 1.30 MiB，執行緒堆疊的 dirty 與壓縮合計約多 3.5 MiB。這次診斷的 footprint 增幅約 8.9 MiB，有三項可見畫面或尺寸斷言失敗。配置記錄本身會計入 footprint，因此以這次擷取定位配置來源。
- **F20 一般配置器重跑。** 未開啟堆疊記錄並縮短最後的循環壓力段後，39/39 項檢查通過，八個工作區的 footprint 增加 20.6 MiB。VM 快照顯示 `Malloc Large (empty)` 的 dirty 與壓縮量約增加 12.3 MiB，八個 pane 的 GPU 資源仍為零。完整套件仍有一次 +29.1 MiB 的失敗，尚未確認那次超標的配置來源。
- **循環 footprint 另有一次超標。** 原始 55 輪收齊取樣，220 次重繪皆正確，每輪都釋放了 swap chain 與 command queue。閒置 footprint 低點約在第 46 輪從 117.4 跳到 127.3 MiB，超過原本 6 MiB 門檻。當時附著影格的位元組數與 internal、compressed 合計大致維持原值，目前未定位增加來源。F25 的第二次和第六次關閉後皆為 116.8 MiB，通過。
- **F26 保持開啟。** 加入綁定結果、前景資格、待綁定狀態、回合 ID 與起始時間是否一致，以及 binder 日誌。完整 App 的 Statusline 階段與五次單獨重跑各通過 104/104，未重現前次失敗。提交 `aa69787`。
- Core 220/220。Claude CLI 端對端三組為 11/11、13/13、63/63，原生與 fallback 狀態各 7/7。Antigravity CLI 核准流程重跑 6/6，首次執行留下的暫存測試資料已移出 harness 目錄，重跑的清理也通過。輸出與配置快照在 `/tmp/osc7501-apply-r4/`。

## F20 與 F26 定向修復

- **F26 已修復測試資料的時間依賴。** 刻意在派送前等待 1.6 秒，超過原本 1.5 秒的配對視窗。缺少收件時間時，binder 把處理時間當成抵達時間，原斷言重現 103/104，候選 pane 為 0，OSC 回合 ID 和開始時間仍相同。在測試資料排隊前依正式 hook socket 的行為記錄收件時間，保留相同延遲後通過 104/104。Core 通過 220/220。這能重現並修正同一斷言的失敗模式，最初那次沒有足夠診斷可辨認原因。
- **F20 保持開啟。** 未新增工作區的對照在同一個採樣間隔中減少 20.95 MiB。定向比較保留原可見畫面與移除畫面，分別增加 9.4 MiB 與 7.7 MiB，兩組皆未重現超標。以原始設定單獨重跑 GPU 套件，39/39 項通過，八個背景工作區增加 7.7 MiB。55 輪都完成採樣，220 次重繪正確，閒置 footprint 低點從 112.4 到 112.6 MiB。先前完整 App 的 +29.1 MiB 尚待定位，原 24 MiB 的門檻繼續用於測試。
- **F20 配置位址對照。** 以完整配置與釋放堆疊記錄執行八工作區探針，footprint 約增加 9.0 MiB。建立前、建立後及閒置時的 VM 快照都只看見同一段 `Malloc Large (empty)`，約 4.3 MiB，這次無新增的空區塊可追查。
- Claude CLI 端對端三組為 11/11、13/13、63/63。定向修復與對照輸出位於 `/tmp/osc7501-target-r5/`。

## F20 完整 App 重驗

- **依原 24 MiB 門檻更新為 fixed。** 包含所有 App 測試階段的執行，八個從未顯示的工作區增加 7.8 MiB。前次原設定單獨執行增加 7.7 MiB。兩次均在原門檻內，既有修補 `43bfc09` 的檢查也確認初始與輸出時均為 0 個 swap chain、0 個 Metal command queue，閒置時沒有影格。完整 App 中的 GPU 階段為 39/39，55 輪全數採樣，220 次重繪正確，早段與末段的閒置 footprint 低點為 133.1 與 121.2 MiB。
- **VM 快照。** 完整 App 透過既有的診斷暫停，在兩個採樣點另讀取 `vmmap`。VM footprint 為 115.1 → 123.0 MiB。以 dirty 加上 swapped 比對，執行緒堆疊約增加 3.45 MiB，`Malloc Small` 約增加 1.61 MiB，`Malloc Large (empty)` 約增加 1.55 MiB。這次的配置變化有區域級證據。先前 +29.1 MiB 的失敗未重現，該次增幅來源仍未確認。輸出及 VM 快照位於 `/tmp/osc7501-f20-full/`。
- `App/scripts/apptest.sh` 退出 0。`App/scripts/e2etest.sh` 退出 0，Claude CLI 三組通過 11/11、13/13、63/63。保留第 4 輪 verify 的歷史判定，等待獨立 verify 更新。
