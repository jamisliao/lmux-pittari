---
change: osc7501-agent-status
date: 2026-12-10
sha: 4be811d
mode: incremental
round: 3
base: 8f2f4fe
findings:
  - { id: F1, severity: CRITICAL, dimension: 3, scenario: "Claude 主回合完成後仍有背景子 agent", file: "App/Sources/LmuxUI/Agent.swift:1060", fix: "協調未收到開始 hook 的回合與晚到的背景 Stop，確保最後一個背景工作結束時只發布一次完成。", status: fixed }
  - { id: F2, severity: CRITICAL, dimension: 3, scenario: "agent 在退出前送出的結尾回報仍可完成回合", file: "App/Sources/LmuxUI/Agent.swift:1151", fix: "保留退出前已歸屬或暫存的 OSC 完成，避免同一執行的清理事件重設其資格或時間界線。", status: fixed }
  - { id: F3, severity: CRITICAL, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:139", fix: "在 clear 與退出後保留原執行與互動 shell 的身分，阻止晚到 SessionEnd 或結尾回報改寫接手程序。", status: fixed }
  - { id: F4, severity: CRITICAL, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:197", fix: "所有清除路徑應建立可比較的時間界線，拒絕清除前送出的 Stop 和壓縮等狀態事件。", status: fixed }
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
  - { id: F20, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/GpuIdle.swift:440", fix: "重現八個從未顯示的 workspace 的閒置 footprint 超出 24 MiB，查明量測或資源保留來源。", status: open }
  - { id: F21, severity: CRITICAL, dimension: 2, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1055", fix: "為已取得有效 OSC done 但遺漏 Stop 的回合提供有界的完成路徑，同時保留 hook 已確認的背景工作。", status: fixed }
  - { id: F22, severity: WARNING, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1138", fix: "保留壓縮期間到達的完成回報，並在符合既有規則的壓縮結束事件後發布一次。", status: fixed, reach: reachable }
  - { id: F23, severity: WARNING, dimension: 5C, scenario: "", file: "Core/Sources/LmuxHooks/AgentState.swift:434", fix: "更新 LmuxHooks README，說明 App 如何呼叫 PaneAgent 的用量限制解除 API。", status: fixed, reach: reachable }
  - { id: F24, severity: CRITICAL, dimension: 2, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:202", fix: "接納可配對到同一回合的開始 hook，同時保留時間界線以拒絕前一回合資料。", status: fixed }
  - { id: F25, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/GpuIdle.swift:507", fix: "重現六次開關 workspace 量測的 8 MiB 門檻失敗並查明 footprint 變動來源。", status: open }
---

# OSC 7501 第 3 輪驗證

以 `8f2f4fe..4be811d` 做增量審查。兩位獨立 reviewer 重讀受影響的狀態、通知、指令交接、前景歸屬、壓縮和用量限制程式，以及對應測試和 living docs。OSC 能力查詢的 parser 和 Codex 專用路徑沿用前輪審查；本輪的自動化測試仍執行完整套件。

| 維度 | 結果 |
| --- | --- |
| 1 · Gherkin 與測試覆蓋 | 18 個場景都有測試對應；F8–F11 的既有缺口已補齊 |
| 2 · 提案目標 | F24，合法的開始 hook 可能被誤判成舊回合資料 |
| 3 · 設計符合度 | F2、F3、F4、F6 重開；F1、F5、F22 已確認 |
| 4 · 程式碼品質 | F7、F13–F16 的原重現條件已確認修復；F2 另有一種遺失結果的順序 |
| 5 · Living docs | F12、F23 已確認；無新增的文件缺口 |

## 重大問題

- **F2 · 退出前的有效 OSC 完成仍可能遺失。** Claude 退出後保留的結尾回報資格能通過歸屬檢查，但中途抵達的同 session `SessionEnd` 重設了回合時間，排隊中的較早 `done` 仍被丟棄。另一種順序是 `done` 已被接受並等候 Stop，之後的退出清理直接刪除暫存結果。參考 `App/Sources/LmuxUI/Agent.swift:251`、`:1151`、`:1481`。
- **F3 · 前一個前景執行仍能干擾接手的程序。** Claude A 先回報有效 `clear`，Claude B 接手並回報 `working`，再送達 A 的 `SessionEnd`。A 的前景群組未被記成已離開，舊 hook 會清除 B 的執行狀態。結尾回報檢查也可能將接手的獨立 Bash 程序認成原互動 shell。參考 `App/Sources/LmuxUI/Agent.swift:139`、`:370`、`:1142`、`:1153`、`:1468`。
- **F4 · 清除狀態後，晚到 hook 仍可恢復舊結果。** OSC `clear` 不會更新時間界線，清除前已送出的主回合 Stop 後到時，仍可透過 hook 備援路徑發布完成。UI Clear Status 雖有時間界線，晚到的 `PreCompact` 仍可把 pane 恢復為執行中。額外重跑另觀察到極接近清除時間的舊 Stop 恢復完成。單獨的時鐘測試證實 hook 時間轉換可能反轉相鄰時間的順序，該次 App 失敗當下的時間值未採集。參考 `App/Sources/LmuxUI/Agent.swift:197`、`:404`、`:1153`。
- **F6 · 已暫存的完成會被晚到的用量限制事件抹除。** 有效 `done` 先進入暫存，較早送出的用量限制 `StopFailure` 隨後抵達時清除暫存。後續工具 hook 即使解除限制，也沒有可發布的完成。現有測試只覆蓋限制先到。參考 `App/Sources/LmuxUI/Agent.swift:1050`、`:1079` 及 `App/Sources/lmux-apptest/NativeProgram.test.swift:406`。
- **F24 · 同一回合的開始 hook 可能被丟棄。** OSC `working` 或畫面備援若先更新回合時間，較早送出的同回合 `UserPromptSubmit` 抵達時會被誤判成舊事件。當 Stop 遺失，tab 和 `lmux wait` 雖會恢復完成，已收到開始 hook 的回合卻走到延後通知的路徑。Hook socket 與 OSC 分開派送，這個順序有正常入口，尚未以真實 CLI 穩定重現。參考 `App/Sources/LmuxUI/Agent.swift:202`、`:670`、`:1196`、`:1256` 及 `Core/Sources/LmuxHooks/HookSocket.swift:223`。

- **F20 · 背景 workspace 的記憶體預算仍會超標。** 八個從未顯示的 workspace 在完整 App 套件增加 23.5 MiB，符合 24 MiB 門檻；獨立 GPU 測試重跑增加 27.2 MiB。重跑仍確認 pane 沒有殘留 swap chain、Metal command queue 或畫面。參考 `App/Sources/lmux-apptest/GpuIdle.swift:440`。
- **F25 · 反覆開關 workspace 後的記憶體預算失敗。** 完整 App 套件在第 2 次到第 6 次關閉之間增加約 13.7 MiB，門檻為 8 MiB。所有暫時 frame layer 已清除，量測仍觀察到 6 個 workspace 和 18 個 pane 存活。此結果建立了測試失敗，測試分析未確認 footprint 增幅的來源。參考 `App/Sources/lmux-apptest/GpuIdle.swift:507`。

## 既有發現與收斂

F1 保持已修復。其原始重現條件是沒有收到開始 hook 的回合，現在在 3 秒後只先解除 tab 和 CLI 等待，通知會等到背景子 agent 結束。程式碼 reviewer 另指出已有開始 hook 的回合若極晚才首次揭露背景工作，3 秒備援可先發出通知。規格 reviewer 確認目前設計保留該備援，且已知有背景工作仍會阻擋完成。本輪依 F1 原始範圍及現行設計判定。

第 3 輪有兩項新增警告未列入 findings，即過期 Stop 清單覆蓋已完成狀態，以及 Clear Status 後前景監看可能持續輪詢。畫面備援造成的同回合 hook 誤判已併入 F24。

本輪重讀的 `App/Sources/LmuxUI/Agent.swift`、`Model.swift` 和 Core hook 狀態檔案由多個場景共用。如需獨立重讀整個變更，可執行 `/upbeat:verify osc7501-agent-status full`。

## 自動化檢查

- Gherkin 驅動，一般來源，要求測試。5 個 E2E、13 個行為情境，無修改既有 feature 或 `.orig`。
- Beat schema 與 `--require-covered-by` 通過。Schema 檢查另有一項活躍變更數量提醒。
- Core 行為測試 220/220。
- Test Trust Audit 不適用。測試主體為 Swift，Python 用於 fixture 和 mock。
- App 完整行為套件退出碼 1。OSC 173/173，GPU 36/37，唯一失敗檢查是 F25。F17–F19 的淺色模式與 hook 遷移預覽檢查通過。
- OSC 針對性重跑 172/173，Clear Status 後拒絕舊 Stop 的檢查失敗，併入 F4。
- GPU 針對性重跑 36/37。後續循環採樣由 55 輪縮短為 12 輪，背景與開關 workspace 的測試步驟及門檻照常執行。開關檢查本次通過，第 2 次到第 6 次為 134.4 → 122.0 MiB；背景 workspace 檢查本次失敗，併入 F20。兩次套件各有一項失敗，未確認與 OSC 改動有因果關係。
- Claude Code 2.1.333 離線 E2E 101/101，含預設套件 87/87、原生 OSC 7/7 和畫面備援 7/7。
- 真實 Antigravity CLI 使用本機 Gemini mock 的核准流程 6/6。首次測試結束時暫存設定清理出現錯誤，重跑的功能與清理均通過。

本輪結果為 `issues-found`，有 7 項待修的 CRITICAL，沒有待修的 WARNING。相比第 2 輪驗證結束時的 10 項開放發現，本輪開放數下降。

## 修復紀錄

- F2、F3、F4、F6、F24 已由同一套執行歸屬與回合規則處理。新增測試涵蓋回報先排隊或先暫存再退出、舊 SessionEnd 晚於同名程式接手、獨立 Bash 取回前景、OSC／UI／session 清除、晚到的用量限制與開始 hook。
- Core 220/220、OSC 狀態 183/183、Claude Code 端對端 101/101、Antigravity 核准端對端 6/6。F20、F25 仍開啟，另行進行記憶體診斷。

### 記憶體追查

- F20：同機使用支援能力查詢、尚未整合原生狀態的對照構建，八個背景 workspace 增加 10.1 MiB；目前分支同一檢查為 9.5 MiB 和 10.2 MiB，均低於 24 MiB 門檻。此前 27.2 MiB 的失敗本輪未重現，配置來源尚未確認。
- F25：新加的選用弱引用診斷顯示六輪各只觀察到最近關閉的 1 個 workspace 和 3 個 pane，同時為零筆索引、零個 native surface。獨立引用追蹤看見 task stack 指向受測 workspace，但拆開其非同步測試函式後，存活觀察相同，且第 2 到第 6 次 footprint 仍增加約 15.4 MiB。已撤回這項試驗，保留診斷和原有預算。原測試流程另兩次通過，尚不能將增幅歸因於該引用或 OSC 改動。

### F20 背景 pane 介面延遲建立

背景 pane 啟動 PTY 與處理輸出及 hook 時，尚未建立 PaneView。第一次顯示時才建立標題列、捲軸及覆蓋介面。背景更新與關閉只處理已存在的 view。

同一執行檔用 0、1、2、4、8 個 pane 在獨立程序中做提前建立與延遲建立的對照。每個數字為該程序相對自己的基線增量，單位 MiB。

| 背景 pane 數 | 建立後・提前 | 建立後・延遲 | 閒置・提前 | 閒置・延遲 |
| ---: | ---: | ---: | ---: | ---: |
| 0 | 0.00 | 0.00 | −0.04 | −0.09 |
| 1 | 5.08 | 2.20 | 1.89 | 2.81 |
| 2 | 8.82 | 6.24 | 4.60 | 3.63 |
| 4 | 20.03 | 17.98 | 9.33 | 7.68 |
| 8 | 43.08 | 38.64 | 16.16 | 16.79 |

8 個背景 pane 在延遲組建立 0 個 view，建立後的 footprint 增量少 4.44 MiB。閒置增量沒有一致下降，F20 繼續開啟。OSC／CLI 187/187、sidebar tabs 72/72、分割與縮放 76/76，10 組對照各通過 2 項檢查。
GPU 檢查 37/37。將最後的循環取樣縮成 12 輪，背景與開關門檻照常執行。八個背景 workspace 增加 13.9 MiB，開關測試第 2 次至第 6 次增加約 0.2 MiB。兩項測試本次通過，F20 與 F25 的間歇性超標仍保留在發現清單。

### F25 分離工作負載

使用 `LMUX_GPU_CLOSE_PROBE` 比較相同節奏的 6 輪。各組各用一個新流程，維持相同的原 workspace 選取和閒置等待。每輪取兩次 allocator relief 後樣本的較低值，與既有 F25 使用相同的第 6 輪減第 2 輪計法。未改既有 8 MiB 門檻。

| 工作負載 | 增量 |
| --- | ---: |
| `wait` 只重選原 workspace 並等待 | +0.02 MiB |
| `hidden` 建立、輸出及關閉，沒有呈現畫面 | +0.08 MiB |
| `shown` 顯示並關閉，沒有額外輸出 | +1.86 MiB |
| `draw` 顯示、輸出及關閉，沒有像素讀回 | +2.17 MiB |
| `readback` 顯示、輸出、讀回像素及關閉 | +2.33 MiB |

五組各通過 5 項診斷檢查，開啟的臨時 pane 均已釋放 native surface。沿用既有完整預熱順序的另一輪 GPU 測試通過 37/37，後續循環採樣使用 12 輪。第 2 至第 6 次關閉約增加 1.6 MiB。

在原流程用新暫存目錄啟用 `LMUX_GPU_CLOSE_SNAPSHOT_DIR`，可在第 3、4 輪完成當輪量測後取快照。此診斷有額外停頓，與五組無外部剖析的數字分開取證。兩輪的 `footprint` 分類均取得，第 3 輪的 `vmmap` 逾時。兩份分類快照之間增加約 1.66 MiB，其中 Malloc Small 的 dirty bytes 增加約 1.48 MiB，IOSurface dirty bytes 持平。過去的 13–15 MiB 跳升未在本次條件重現，F25 維持開啟，尚未確認有待修的配置來源。
