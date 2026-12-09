---
change: osc7501-agent-status
date: 2026-12-09
sha: 1675cbc
mode: full
round: 1
findings:
  - { id: F1, severity: CRITICAL, dimension: 3, scenario: "Claude 主回合完成後仍有背景子 agent", file: "App/Sources/LmuxUI/Agent.swift:1037", fix: "在發布完成通知及命令 dock 交接前，關聯 OSC 完成和 Stop 的背景子 agent 清單，並驗證兩種到達順序。", status: fixed }
  - { id: F2, severity: CRITICAL, dimension: 3, scenario: "agent 在退出前送出的結尾回報仍可完成回合", file: "App/Sources/LmuxUI/Agent.swift:716", fix: "清除已退出的 session 綁定時保留已確認的完成結果，並保留可辨識一筆排隊中結尾回報的前景證據。", status: fixed }
  - { id: F3, severity: CRITICAL, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1117", fix: "確認前景群組換手時結束原有回報綁定和待配對事件，再綁定接手的程序。", status: fixed }
  - { id: F4, severity: CRITICAL, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:935", fix: "用程序、session 和回合邊界篩選 PermissionRequest 與 Stop，並在確認取消時清除未配對資料。", status: fixed }
  - { id: F5, severity: CRITICAL, dimension: 3, scenario: "未回報進行中仍可辨認第二次核准", file: "App/Sources/LmuxUI/Agent.swift:947", fix: "讓第二個獨立核准請求發出 lmux wait 可觀察的狀態事件。", status: fixed }
  - { id: F6, severity: CRITICAL, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:957", fix: "讓具備資格的主回合 hook 解除用量限制等待，同時維持 OSC 對一般工作狀態的控制。", status: fixed }
  - { id: F7, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:959", fix: "Antigravity 的 hook 回報 fullyIdle 為 false 後，保留背景工作狀態直到收到對應的解除訊號。", status: fixed }
  - { id: F8, severity: WARNING, dimension: 1B, scenario: "Antigravity 回報正在等待使用者", file: "App/Sources/lmux-apptest/NativeProgram.test.swift:18", fix: "使用實際 Antigravity CLI 的預設設定驗證核准等待與恢復。", status: fixed, reach: reachable }
  - { id: F9, severity: WARNING, dimension: 1B, scenario: "hook 和回報描述同一次狀態轉換", file: "App/Sources/lmux-apptest/NativeProgram.test.swift:245", fix: "兩種 Stop 與 OSC 到達順序都驗證完成通知的識別碼、內容、已讀狀態、時間和桌面通知筆數。", status: fixed, reach: reachable }
  - { id: F10, severity: WARNING, dimension: 1B, scenario: "前一次核准的晚到 hook 不會改寫下一次等待", file: "App/Sources/lmux-apptest/NativeProgram.test.swift:218", fix: "補上前一筆核准 hook 在第二次等待開始後才首次送達的測試。", status: fixed, reach: reachable }
  - { id: F11, severity: WARNING, dimension: 1B, scenario: "未回報進行中仍可辨認第二次核准", file: "App/Sources/lmux-apptest/NativeProgram.test.swift:232", fix: "先送第二次相同的 blocked OSC，再送不同 request ID 的 hook，並驗證第二筆通知與 CLI wait。", status: fixed, reach: reachable }
  - { id: F12, severity: WARNING, dimension: 5C, scenario: "", file: "App/README.md:89", fix: "更新 App 模組文件，說明 PTY 狀態回報、前景程序群組與既有 hook 路徑的分工。", status: fixed, reach: reachable }
  - { id: F13, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:734", fix: "在 Clear Status 操作時一併清除 native 回報的去重和事件配對資料。", status: fixed, reach: reachable }
  - { id: F14, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1083", fix: "配對 OSC error 與 StopFailure，讓兩種到達順序都只對同一失敗回合發出一筆通知。", status: fixed, reach: reachable }
  - { id: F15, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Rewind.swift:144", fix: "讓選取位置的標題查找與選單解析使用同一個作用中的 Rewind 區塊。", status: fixed, reach: reachable }
  - { id: F16, severity: SUGGESTION, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1050", fix: "以先前的 OSC 回報和已知的回合邊界辨識新回合，避免畫面 fallback 提前設為 running 時保留舊回合資料。", status: open, reach: speculative }
  - { id: F17, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/SessionCommandDockLayoutTests.swift:335", fix: "確認淺色模式切換後 canvas 的 paneGap 與顏色 token 符合測試預期。", status: fixed }
  - { id: F18, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/SessionCommandDockLayoutTests.swift:428", fix: "確認淺色模式切換後標題列與選取狀態的顏色 token 符合測試預期。", status: fixed }
  - { id: F19, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/NewUser.swift:591", fix: "確認 hook 遷移預覽讀取 Ghostty 套用目前主題後的有效 shell 指令。", status: fixed }
  - { id: F20, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/GpuIdle.swift:440", fix: "重現八個背景 workspace 的閒置記憶體量測並確認超出預算的來源。", status: fixed }
---

# OSC 7501 完整驗證

第 1 輪驗證以 `1675cbc` 為準。兩位獨立 agent 分別檢查規格和程式碼，共審閱 18 個 Gherkin 情境（5 個 E2E、13 個行為情境）。

| 驗證面向 | 結果 |
| --- | --- |
| Gherkin 與覆蓋 | 18 個情境皆有對應測試，4 個只覆蓋部分行為 |
| 提案 | 3 個目標皆有對應實作 |
| 設計 | 6 項重大缺口 |
| App 自動化 | 4 個失敗斷言 |
| 程式碼 | 1 項額外重大缺口、3 項警告、1 項建議 |
| 維護文件 | 1 項 App 模組文件落差 |

## 重大問題

- **F1 · Claude 背景工作。** 若 OSC `done` 先於首次揭露背景子 agent 的 `Stop` 抵達，lmux 會先發出完成通知，隨後退回執行中。最後一個子 agent 結束時沒有待發布的完成結果，命令 dock 可能缺少交接。
- **F2 · 正常退出。** 切回 shell 的標題事件可能清掉識別排隊中結尾回報所需的證據，`SessionEnd` 也可能清除已確認的結果。
- **F3 · 前景群組換手。** 舊群組還活著時可能保留狀態控制權。同名新程序接手後也可能沿用舊群組的通知與 `Stop` 資料。
- **F4 · 回合關聯。** 上一回合晚到的 PermissionRequest 或 Stop 可改寫本回合的通知、摘要或交接。確認取消時也有未配對資料殘留。
- **F5 · 第二次核准。** 連續兩次獨立核准請求可更新通知，卻因 pane 最終狀態相同而漏掉 `lmux wait --until needs-you` 所需的事件。
- **F6 · 用量限制。** Native 路徑略過既有 hook 的解除條件，合法的 OSC 完成回報可能持續被抑制。
- **F7 · Antigravity 背景工作。** `Stop(fullyIdle: false)` 設定執行中，但後續 OSC `idle` 或 `done` 在背景工作仍進行時即可覆寫狀態。

- **F17–F18 · App 淺色模式。** 命令 dock 的 canvas 間距／顏色檢查與標題列／選取狀態顏色檢查失敗。
- **F19 · App hook 遷移預覽。** 切換 Ghostty 主題後，遷移預覽讀取目前 shell 指令的檢查失敗。
- **F20 · App GPU 閒置。** 八個背景 workspace 閒置後增加 27.3 MiB，超過每個 3 MB 的測試上限。量測時另有一個 worktree 的 App 測試同時執行。

## 警告與建議

- **F8–F11 · 測試覆蓋。** 補驗實際 Antigravity CLI、OSC 先到時的完整通知、上一筆核准 hook 首次晚到，以及第二筆 blocked 先到時的 CLI wait。
- **F12 · 文件。** App README 尚未說明新的 PTY 狀態回報與前景群組欄位。
- **F13 · 清除狀態。** 清除後保留的去重資料可能吃掉下一筆相同的有效 OSC 回報。
- **F14 · 失敗通知。** 同一回合的 OSC `error` 和 `StopFailure` 可各自發出一筆通知。
- **F15 · Rewind。** 舊輸出若含相同的指示文字，可能被用來計算作用中選單的索引。
- **F16 · 畫面 fallback。** 畫面先設成執行中、OSC 隨後才到的時序可能保留舊回合資料。此項仍待重現。

## 自動化檢查

- Beat change validator 通過，另有一項關於 repository 內活躍變更數量的提醒。
- Gherkin lint 通過，無警告。
- Core 行為測試通過，220/220。
- App 行為測試全套退出碼為 1，共 4 個失敗斷言。OSC 7501、`lmux wait` 與 `lmux list` 的 `--agents` 子套件通過，56/56。
- 隔離重跑 `apptest.sh --session-command-dock canvas-material chrome-material` 與 `apptest.sh --session-hooks`，兩組均退出 1，重現 F17、F18、F19。GPU 數值來自本輪全套測試。
- 真實 Claude Code 2.1.333 搭配本地模擬 API 的 E2E 通過。Session hooks 11/11、命令 dock 13/13、Rewind 63/63；停用 OSC 的 fallback 與啟用 OSC 的執行指示各 7/7。
- 測試主體使用 Swift，Python 僅用於 fixture，本輪 Test Trust Audit 不適用。

本輪結果為 `issues-found`，共 11 項重大問題、8 項警告與 1 項建議。維持 `phase: verify`。

## Apply 重跑紀錄

- **F20。** 獨立重跑 GPU 閒置測試通過 37/37，完成 55 輪取樣。八個背景 workspace 的 footprint 增加 9.4 MiB，沒有 swap chain、Metal command queue 或隱藏 frame 殘留。原上限維持每個 3 MiB，本次未重現先前的 27.3 MiB。
- **F8。** 實際 Antigravity CLI 1.5.26 在獨立設定目錄送出 OSC 7501 查詢，收到支援回覆後回報 `blocked`，畫面顯示登入選單。工具核准與核准後恢復需已登入的測試帳號，維持開啟。

## F8 重跑紀錄

使用 Antigravity CLI 1.5.27、獨立設定目錄與本機 Gemini 模擬服務。CLI 以預設 OSC 設定協商及回報，lmux 在工具要求核准時顯示等待回應，接受單次核准後顯示進行中，收到指令結果後顯示完成。此測試不需登入。`App/scripts/apptest.sh --agy-native` 通過 6/6。
