---
change: osc7501-agent-status
date: 2026-12-14
sha: f28bde0
mode: incremental
round: 10
base: f28bde0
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
  - { id: F10, severity: WARNING, dimension: 1C, scenario: "前一次核准的晚到 hook 不會改寫下一次等待", file: "App/Sources/lmux-apptest/NativeProgram.test.swift:998", fix: "用遞增時間建立兩次等待，確認兩次等待都成立，再驗證首次晚到的舊 hook 不會改寫通知。", status: fixed, reach: reachable }
  - { id: F11, severity: WARNING, dimension: 1B, scenario: "未回報進行中仍可辨認第二次核准", file: "App/Sources/lmux-apptest/NativeProgram.test.swift:232", fix: "先送第二次相同的 blocked OSC，再送不同 request ID 的 hook，並驗證第二筆通知與 CLI wait。", status: fixed, reach: reachable }
  - { id: F12, severity: WARNING, dimension: 5C, scenario: "", file: "App/README.md:221", fix: "讓 Antigravity 小節說明有效 OSC 如何更新常規狀態，以及 hook fallback 與 session 事件的分工。", status: fixed, reach: reachable }
  - { id: F13, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:734", fix: "在 Clear Status 操作時一併清除 native 回報的去重和事件配對資料。", status: fixed, reach: reachable }
  - { id: F14, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:555", fix: "保留首筆 OSC 綁定前由 hook fallback 發出的 StopFailure 通知 ID，再驗證後續 OSC error 只更新同一筆通知。", status: fixed, reach: reachable }
  - { id: F15, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Rewind.swift:144", fix: "讓選取位置的標題查找與選單解析使用同一個作用中的 Rewind 區塊。", status: fixed, reach: reachable }
  - { id: F16, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1147", fix: "讓畫面 fallback 和 OSC 共用可辨識的新回合邊界，並驗證 lmux send 觸發的畫面先到順序。", status: fixed, reach: reachable }
  - { id: F17, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/SessionCommandDockLayoutTests.swift:335", fix: "確認淺色模式切換後 canvas 的 paneGap 與顏色 token 符合測試預期。", status: fixed }
  - { id: F18, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/SessionCommandDockLayoutTests.swift:428", fix: "確認淺色模式切換後標題列與選取狀態的顏色 token 符合測試預期。", status: fixed }
  - { id: F19, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/NewUser.swift:591", fix: "確認 hook 遷移預覽讀取 Ghostty 套用目前主題後的有效 shell 指令。", status: fixed }
  - { id: F20, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/GpuIdle.swift:574", fix: "對照完整 App 套件與單獨執行的分段 footprint，找出八個從未顯示的 workspace 偶爾超出 24 MiB 的來源。", status: fixed }
  - { id: F21, severity: CRITICAL, dimension: 2, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1055", fix: "為已取得有效 OSC done 但遺漏 Stop 的回合提供有界的完成路徑，同時保留 hook 已確認的背景工作。", status: fixed }
  - { id: F22, severity: WARNING, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1138", fix: "保留壓縮期間到達的完成回報，並在符合既有規則的壓縮結束事件後發布一次。", status: fixed, reach: reachable }
  - { id: F23, severity: WARNING, dimension: 5C, scenario: "", file: "Core/Sources/LmuxHooks/AgentState.swift:434", fix: "更新 LmuxHooks README，說明 App 如何呼叫 PaneAgent 的用量限制解除 API。", status: fixed, reach: reachable }
  - { id: F24, severity: CRITICAL, dimension: 2, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:202", fix: "接納可配對到同一回合的開始 hook，同時保留時間界線以拒絕前一回合資料。", status: fixed }
  - { id: F25, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/GpuIdle.swift:712", fix: "以原始 GPU 設定驗證六次開關 workspace 的閒置 footprint 在第二次之後符合 8 MiB 增幅門檻。", status: fixed }
  - { id: F26, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/AgentHUDUITests.swift:724", fix: "為 Codex 重新綁定的測試資料在排隊前記錄 hook 收件時間，確認派送延遲超過配對視窗時仍保留同一 OSC 回合。", status: fixed }
  - { id: F27, severity: CRITICAL, dimension: 1C, scenario: "Antigravity 回報正在等待使用者", file: "App/Sources/lmux-apptest/NativeProgram.test.swift:43", fix: "讓隔離的真實 Antigravity fixture 穩定完成首次啟動，並在核對 OSC idle 與本機測試 provider 後進入原本的核准流程。", status: fixed }
  - { id: F28, severity: CRITICAL, dimension: 1C, scenario: "", file: "Core/Tests/LmuxHooksTests/SocketEndToEndTests.swift:252", fix: "診斷 Core hook 延遲首跑超過 100 ms 的原因，依程序啟動、hook 入口與送達時間比較全套測試及單獨重跑。", status: fixed }
  - { id: F29, severity: CRITICAL, dimension: 3, scenario: "兩種完成事件順序都只顯示本回合的待確認指令一次", file: "App/Sources/LmuxUI/SessionCommandHandoffs.swift:313", fix: "目前由 OSC 開始的 Claude 回合必須配對主回合 Stop，且完成條件仍成立，才登記或發布待確認指令。", status: fixed }
  - { id: F30, severity: CRITICAL, dimension: 3, scenario: "兩種完成事件順序都只顯示本回合的待確認指令一次", file: "App/Sources/LmuxUI/Agent.swift:1319", fix: "在 hook fallback 進入新回合時重設舊 Stop、通知 ID 與指令登記，再驗證後續首筆 OSC working 和 done 歸屬新回合。", status: fixed }
  - { id: F31, severity: CRITICAL, dimension: 3, scenario: "重送同一次等待不會新增通知", file: "App/Sources/LmuxUI/Agent.swift:700", fix: "有效的 OSC blocked 必須等回報或配對 hook 確認解除，再允許退出等待狀態，並驗證 lmux send 換行後的重送 blocked。", status: fixed }
  - { id: F32, severity: CRITICAL, dimension: 3, scenario: "Claude 回報開始執行沒有開始 hook 的指令", file: "App/Sources/LmuxUI/Agent.swift:1301", fix: "辨識暫存完成後可歸屬的新工作或等待，讓舊計時器不能套用過期完成。", status: fixed }
  - { id: F33, severity: CRITICAL, dimension: 3, scenario: "重送同一次等待不會新增通知", file: "App/Sources/LmuxUI/Agent.swift:1151", fix: "同一前景程序首次綁定 session 時保留已接受的 OSC 等待與原通知。", status: fixed }
  - { id: F34, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1166", fix: "讓 OSC 開始的新回合建立回覆時間界線，避免 lmux wait --json 回傳上一回合內容。", status: fixed }
  - { id: F35, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/NativeProgram.test.swift:622", fix: "查明同名程序接手後偶發未通過自身完成檢查的原因，驗證新程序獨立完成。", status: fixed }
  - { id: F36, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/scripts/apptest.sh:53", fix: "確認 Antigravity 測試程序結束並停止寫檔後再清理暫存目錄，讓清理失敗反映在結束碼。", status: fixed }
  - { id: F37, severity: CRITICAL, dimension: 4, scenario: "重送同一次等待不會新增通知", file: "App/Sources/LmuxUI/Agent.swift:258", fix: "同程序的 PermissionRequest 已綁定 session 時，保留後送 startup 前的有效等待及通知。", status: fixed }
  - { id: F38, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1157", fix: "在 idle_prompt 後讓有效的 working 回報能更新執行狀態，避免錯誤完成通知。", status: fixed }
  - { id: F39, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:415", fix: "同一 Antigravity 回合拒絕比已接受 Stop 更早送出的背景狀態，避免重啟已完成工作。", status: fixed }
  - { id: F40, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/P2Tests.swift:980", fix: "在無休眠干擾時重驗 Stop 後標題、側欄和歷史更新三項斷言。", status: fixed }
  - { id: F41, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/LiquidGlassTelemetryTests.swift:1137", fix: "在無休眠干擾時重驗 JSONL 遙測更新。", status: fixed }
  - { id: F42, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/ScrollbackTests.swift:61", fix: "排除闔蓋休眠干擾，以相同執行檔和原始逾時條件重驗 shell 提示符號、輸出儲存與還原。", status: fixed }
---

# OSC 7501 第十輪增量驗證

**通過。** 未結案重大問題 0 項。第九輪的 F37–F39 已通過獨立審查和回歸測試。首次完整 App 執行有一次逾時，兩次定向重驗均通過。

## 審查範圍

基準與 HEAD 都是 f28bde0。提交間的差異為空。以第九輪保留的兩個原始檔快照比對工作區，Agent.swift 增 44 行、減 11 行，NativeProgram.test.swift 增 58 行、減 4 行。另讀取新增的[事件規則與狀態圖](event-policy.md)。

兩位審查者獨立檢查啟動事件、等待、閒置提醒、壓縮、Stop 順序、指令交接和備援。未重新逐項審查能力協商、程序退出與更替、Codex 直接回報及未變更的實作。Agent.swift 是共用入口。如需全面重讀可選用 `/beat:verify osc7501-agent-status full`。

| 維度 | 結果 |
|---|---|
| 1 情境與測試 | Gherkin 驅動，5 個 E2E、13 個行為情境。增量範圍內的案例有對應測試。 |
| 2 提案 | 有效 OSC 維護一般狀態。沒有有效 OSC 時保留備援。 |
| 3 設計 | 已先綁定的同一等待保留通知。閒置提醒不會誤發完成。另有 1 項非阻擋提醒。 |
| 4 程式碼 | 較早送出的 Antigravity Stop 無法覆寫新回覆或重啟工作。另有 1 項非阻擋提醒。 |
| 5 文件 | 增量範圍無同步缺口。 |

本輪 2 項新警告依第三輪後規則只計數，不新增待辦。結構及 feature lint 均無錯誤，全庫有 5 個進行中變更的既有提示。未結案數維持 0，無發散。

## 自動化測試

測試使用隔離副本。已比對 App、Core 原始碼、Core 測試及腳本，並核對兩個增量檔案的 SHA-256。Ghostty 基準為 ff23824213b8d7ab7a07dca6a7e0d68cad51b802。

- 行為測試。Core 219 項通過，hook 送達 p95 22.12 ms。Agent 277/277。GPU 39/39，F20 增加 8.219 MiB，F25 增加 0.625 MiB。上輪 F40、F41 本次首次執行均通過。
- 端對端測試。真實 CLI 搭配本機模擬服務。Claude 87/87，原生及備援各 7/7，Antigravity 7/7 且清理成功，Codex 104/104。
- F42。完整 App 退出 1。唯一失敗斷言是一般 shell 在 10 秒內未就緒。前一階段時間記錄為 15:14:56，系統於 15:14:55 闔蓋休眠，15:29:41 完全喚醒。時間重疊，無法證實唯一原因。以同一份二進位檔、原有隔離環境和原始斷言單獨重跑兩次，每次儲存 16/16、還原 10/10，均退出 0。依重驗結案，未修改程式或放寬條件。未重跑整套 App。

本機紀錄位於 `/tmp/lmux-verify10.SWiAx8/`，包含 previous.md、app.log、scroll-1.log、scroll-2.log、core-details 及各 CLI 紀錄。
