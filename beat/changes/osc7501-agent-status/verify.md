---
change: osc7501-agent-status
date: 2026-12-10
sha: 1062e52
mode: incremental
round: 6
base: 7230a14
findings:
  - { id: F1, severity: CRITICAL, dimension: 3, scenario: "Claude 主回合完成後仍有背景子 agent", file: "App/Sources/LmuxUI/Agent.swift:1060", fix: "協調未收到開始 hook 的回合與晚到的背景 Stop，確保最後一個背景工作結束時只發布一次完成。", status: fixed }
  - { id: F2, severity: CRITICAL, dimension: 3, scenario: "agent 在退出前送出的結尾回報仍可完成回合", file: "App/Sources/LmuxUI/Agent.swift:1360", fix: "即使缺少開始 hook 和 Stop，也須在退出時發布有效的暫存完成，並辨識確實啟動該程序且收回前景的互動 shell。", status: fixed }
  - { id: F3, severity: CRITICAL, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:139", fix: "在 clear 與退出後保留原執行與互動 shell 的身分，阻止晚到 SessionEnd 或結尾回報改寫接手程序。", status: fixed }
  - { id: F4, severity: CRITICAL, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:418", fix: "保留足以辨識原 reporter 的身分，讓同群組的有效 OSC clear 在完成已發布後仍建立失效時間，並驗證早於 clear 的晚到 hook 不會改寫該結果。", status: fixed }
  - { id: F5, severity: CRITICAL, dimension: 3, scenario: "未回報進行中仍可辨認第二次核准", file: "App/Sources/LmuxUI/Agent.swift:947", fix: "讓第二個獨立核准請求發出 lmux wait 可觀察的狀態事件。", status: fixed }
  - { id: F6, severity: CRITICAL, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1050", fix: "保留已暫存的 OSC 完成跨越晚到的用量限制 StopFailure，解除限制後發布一次。", status: fixed }
  - { id: F7, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:959", fix: "Antigravity 的 hook 回報 fullyIdle 為 false 後，保留背景工作狀態直到收到對應的解除訊號。", status: fixed }
  - { id: F8, severity: WARNING, dimension: 1B, scenario: "Antigravity 回報正在等待使用者", file: "App/Sources/lmux-apptest/NativeProgram.test.swift:18", fix: "使用實際 Antigravity CLI 的預設設定驗證核准等待與恢復。", status: fixed, reach: reachable }
  - { id: F9, severity: WARNING, dimension: 1B, scenario: "hook 和回報描述同一次狀態轉換", file: "App/Sources/lmux-apptest/NativeProgram.test.swift:552", fix: "第一次 Stop 到達前先取得 OSC 發布的基本通知，再驗證補入文字保留 ID、時間、已讀狀態與桌面通知筆數。", status: fixed, reach: reachable }
  - { id: F10, severity: WARNING, dimension: 1B, scenario: "前一次核准的晚到 hook 不會改寫下一次等待", file: "App/Sources/lmux-apptest/NativeProgram.test.swift:218", fix: "補上前一筆核准 hook 在第二次等待開始後才首次送達的測試。", status: fixed, reach: reachable }
  - { id: F11, severity: WARNING, dimension: 1B, scenario: "未回報進行中仍可辨認第二次核准", file: "App/Sources/lmux-apptest/NativeProgram.test.swift:232", fix: "先送第二次相同的 blocked OSC，再送不同 request ID 的 hook，並驗證第二筆通知與 CLI wait。", status: fixed, reach: reachable }
  - { id: F12, severity: WARNING, dimension: 5C, scenario: "", file: "App/README.md:221", fix: "讓 Antigravity 小節說明有效 OSC 如何更新常規狀態，以及 hook fallback 與 session 事件的分工。", status: open, reach: reachable }
  - { id: F13, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:734", fix: "在 Clear Status 操作時一併清除 native 回報的去重和事件配對資料。", status: fixed, reach: reachable }
  - { id: F14, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1083", fix: "配對 OSC error 與 StopFailure，讓兩種到達順序都只對同一失敗回合發出一筆通知。", status: fixed, reach: reachable }
  - { id: F15, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Rewind.swift:144", fix: "讓選取位置的標題查找與選單解析使用同一個作用中的 Rewind 區塊。", status: fixed, reach: reachable }
  - { id: F16, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1147", fix: "讓畫面 fallback 和 OSC 共用可辨識的新回合邊界，並驗證 lmux send 觸發的畫面先到順序。", status: fixed, reach: reachable }
  - { id: F17, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/SessionCommandDockLayoutTests.swift:335", fix: "確認淺色模式切換後 canvas 的 paneGap 與顏色 token 符合測試預期。", status: fixed }
  - { id: F18, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/SessionCommandDockLayoutTests.swift:428", fix: "確認淺色模式切換後標題列與選取狀態的顏色 token 符合測試預期。", status: fixed }
  - { id: F19, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/NewUser.swift:591", fix: "確認 hook 遷移預覽讀取 Ghostty 套用目前主題後的有效 shell 指令。", status: fixed }
  - { id: F20, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/GpuIdle.swift:574", fix: "對照完整 App 套件與單獨執行的分段 footprint，找出八個從未顯示的 workspace 偶爾超出 24 MiB 的來源。", status: open }
  - { id: F21, severity: CRITICAL, dimension: 2, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1055", fix: "為已取得有效 OSC done 但遺漏 Stop 的回合提供有界的完成路徑，同時保留 hook 已確認的背景工作。", status: fixed }
  - { id: F22, severity: WARNING, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1138", fix: "保留壓縮期間到達的完成回報，並在符合既有規則的壓縮結束事件後發布一次。", status: fixed, reach: reachable }
  - { id: F23, severity: WARNING, dimension: 5C, scenario: "", file: "Core/Sources/LmuxHooks/AgentState.swift:434", fix: "更新 LmuxHooks README，說明 App 如何呼叫 PaneAgent 的用量限制解除 API。", status: fixed, reach: reachable }
  - { id: F24, severity: CRITICAL, dimension: 2, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:202", fix: "接納可配對到同一回合的開始 hook，同時保留時間界線以拒絕前一回合資料。", status: fixed }
  - { id: F25, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/GpuIdle.swift:507", fix: "以原始 GPU 設定驗證六次開關 workspace 的閒置 footprint 在第二次之後符合 8 MiB 增幅門檻。", status: fixed }
  - { id: F26, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/AgentHUDUITests.swift:724", fix: "為 Codex 重新綁定的測試資料在排隊前記錄 hook 收件時間，確認派送延遲超過配對視窗時仍保留同一 OSC 回合。", status: fixed }
  - { id: F27, severity: CRITICAL, dimension: 1C, scenario: "Antigravity 回報正在等待使用者", file: "App/Sources/lmux-apptest/NativeProgram.test.swift:43", fix: "讓隔離的真實 Antigravity fixture 穩定完成首次啟動，並在核對 OSC idle 與本機測試 provider 後進入原本的核准流程。", status: fixed }
  - { id: F28, severity: CRITICAL, dimension: 1C, scenario: "", file: "Core/Tests/LmuxHooksTests/SocketEndToEndTests.swift:252", fix: "診斷 Core hook 延遲首跑超過 100 ms 的原因，依程序啟動、hook 入口與送達時間比較全套測試及單獨重跑。", status: open }
---

# osc7501-agent-status · 第 6 輪增量驗證

兩位獨立 agent 審查 `7230a14..1062e52`，重讀 OSC 綁定與清除的生命週期、Antigravity 啟動與核准、相關規格及既有 findings。Ghostty parser、完整 Codex 綁定和無關 UI/GPU 實作未再逐行審查。自動化測試涵蓋完整 Core、App 與此變更的真實 CLI 流程。

| 維度 | 結果 |
|---|---|
| 1 · Gherkin、覆蓋與測試品質 | 18 個場景均有對應測試。F27 啟動與核准複驗通過。F20 和 F28 有實際測試失敗。 |
| 2 · 提案符合度 | 相關狀態、通知與既有 fallback 行為通過。 |
| 3 · 設計符合度 | F4 通過。已顯示的完成結果在原前景程序執行 clear 後保留，清除前送出的 hook 無法重綁 session。 |
| 4 · 程式碼品質 | 獨立審查無新發現。F7、F13–F16 複驗通過。 |
| 5 · 文件同步 | F12 重新打開。Antigravity 小節仍寫只使用 hooks。 |

## 未結案

- **F20 · 背景工作區閒置 footprint 超標。** 完整 `apptest.sh` 在八個從未顯示的工作區量到 **+24.9 MiB**，門檻為 **24 MiB**，GPU 38/39。基線 115.22 MiB，建立後 137.58 MiB，準備完成 140.08 MiB，閒置後 140.10 MiB。八個 pane 無保留 swap chain、Metal command queue 或影格。單獨重跑 `apptest.sh --gpu-idle` 為 **+7.6 MiB**、39/39，退出 0。保留完整套件的失敗，供比對兩次量測。參考 `App/Sources/lmux-apptest/GpuIdle.swift:574`。
- **F28 · Core hook 程序啟動至事件送達延遲超標。** 首跑 p95 **152.90 ms**，門檻 **100 ms**，退出 1。最慢樣本在啟動後 241.97 ms 才進入 hook，從 hook 入口到送達為 1.91 ms。兩次單獨重跑各 220/220、退出 0，p95 分別為 **16.02 ms**、**12.10 ms**。本輪 diff 未改 Core，初次超標原因待確認。參考 `Core/Tests/LmuxHooksTests/SocketEndToEndTests.swift:252`。
- **F12 · Antigravity 文件仍寫只使用 hooks。** 共用的 agent 段落已描述 OSC 與 hook 分工，但個別 CLI 段落仍需同步。參考 `App/README.md:90`、`:221`。

## 修正複驗

- **F4** 通過 202/202 的 App agent 套件。原前景程序在 SessionEnd 後的有效 clear 設定失效時間，拒絕較早的 hook，退出後仍保留原結果和一筆通知。待發布結果的取消亦通過。參考 `App/Sources/LmuxUI/Agent.swift:416` 與 `App/Sources/lmux-apptest/NativeProgram.test.swift:392`。
- **F27** 的三次真實 Antigravity 測試均使用新隔離設定，各 7/7、退出 0。確認 OSC idle、本機 Gemini mock、核准等待、執行中和完成。第 1、3 次在退出時留下暫存設定目錄，已移到測試紀錄目錄供追查。兩次的核准流程皆通過。
- **F17–F19** 的淺色模式與主題切換後 hook 遷移檢查通過。**F25** 完整套件第二次至第六次關閉後的 footprint 由 131.0 降至 114.2 MiB，單獨重跑由 114.4 至 116.8 MiB，均符合 8 MiB 門檻。兩次各完成 55 輪採樣及 220 次重繪。**F26** Statusline 104/104，Codex 接手保留活動 ID 與開始時間。

## 測試與結論

- Gherkin 驅動、一般來源，5 個 E2E、13 個行為場景，無既有 feature 或 `.orig` 變動。`lint-features --require-covered-by` 及 Beat schema 退出 0，schema 有活躍變更數量提醒。
- 完整 App headless 套件退出 1，失敗項為 F20。App SwiftPM 本身沒有 test target，實際 App 檢查由 headless 套件執行。Core 行為測試首跑和兩次重跑如 F28 所列。
- 真實 Claude E2E 各組為 11/11、13/13、63/63，原生 OSC 與 fallback 各 7/7，皆退出 0。使用 Swift 測試，Python 僅作 fixture 與 mock，Test Trust Audit 不適用。
- 測試輸出位於 `/tmp/osc7501-verify-r6.1wmYUE/`。

**未通過，2 項 CRITICAL、1 項 WARNING。** 上一輪驗證有 2 項未結案，本輪有 3 項。F4、F27 都已通過，F20、F28 是兩項效能量測失敗，F12 是文件落差。進入下一輪修復前，先核對 `1062e52` 的修改範圍，對照完整套件與單跑的量測環境。後續變更宜各自處理 OSC 功能與效能測試穩定性。若需要重新審查共用的 `Agent.swift` 與 `NativeProgram.test.swift` 以外的實作，可指定 `/upbeat:verify osc7501-agent-status full`。
