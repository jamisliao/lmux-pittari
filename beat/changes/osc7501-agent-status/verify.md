---
change: osc7501-agent-status
date: 2026-12-10
sha: 7230a14
mode: incremental
round: 5
base: 3a0ef76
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
  - { id: F27, severity: CRITICAL, dimension: 1C, scenario: "Antigravity 回報正在等待使用者", file: "App/Sources/lmux-apptest/NativeProgram.test.swift:43", fix: "讓隔離的真實 Antigravity fixture 穩定完成首次啟動，並在核對 OSC idle 與本機測試 provider 後進入原本的核准流程。", status: fixed }
---

# OSC 7501 第 5 輪驗證

本輪增量範圍為 `3a0ef76..7230a14`。兩位獨立審查員重讀變更影響的 Claude／Antigravity 退出與清除、未顯示 pane 的渲染啟用、Codex 綁定測試，以及對應規格與文件。未變更的能力查詢 parser、Codex 狀態實作與 CLI 指令路徑沿用前輪審查。自動化測試照完整套件執行。

| 維度 | 結果 |
| --- | --- |
| 1 · Gherkin 與測試覆蓋 | 18 個場景皆有測試對應。F27 記錄真實 Antigravity 測試的一次啟動失敗。 |
| 2 · 提案目標 | 原生狀態回報、hook fallback 與 Codex 相容路徑都有實作證據。 |
| 3 · 設計符合度 | F4 再開。已發布結果之後的清除路徑仍會漏掉事件時間界線。 |
| 4 · 程式碼品質 | 獨立審查確認 F4 的程式路徑，F7、F13–F16 仍為已修復。 |
| 5 · Living docs | App README 涵蓋 PTY 狀態來源及背景工作區延後渲染。 |

## 重大問題

- **F4 · 已發布結果在 SessionEnd 之後仍可能漏掉 OSC clear。** 原 reporter 仍在前景時，`SessionEnd` 會保留已顯示的完成結果，同時刪除 clear 判定所需的 reporter 身分。接著抵達的同群組 clear 因找不到 reporter，被擋在寫入失效時間之前。清除前已送出的同群組 hook 隨後可能重新綁定已結束的 session，改寫 pane 狀態。這與原 F4 的清除時間界線是同一缺口，待發布結果的取消案例已通過審查。補上已發布結果的交錯測試，並確保兩種情境下的有效 clear 都會建立時間界線。參考 `App/Sources/LmuxUI/Agent.swift:416`、`:1256`、`:1298`、`:939` 及 `App/Sources/lmux-apptest/NativeProgram.test.swift:385`。

- **F27 · 真實 Antigravity 測試在首次啟動畫面停住。** 一次隔離重跑停在配色選擇畫面，核對 OSC idle 與測試 provider 的兩個檢查都失敗，這次執行退出 1。下一次使用新隔離 profile 時 6/6 通過。保留這次失敗以追查測試何時能辨認首次啟動畫面並進入 OSC 核准流程。參考 `App/Sources/lmux-apptest/NativeProgram.test.swift:22`、`:43`、`:60` 及 `App/scripts/apptest.sh:252`。

## 既有發現

- F2 的兩條修復路徑已確認。原 shell 取回前景時可發布仍待處理的有效完成；巢狀 shell 退出場景也能找到實際收回前景的 shell。
- F26 的測試資料現在使用排隊前的收件時間，並保留超過綁定視窗的派送延遲，檢查 session、回合 ID 與開始時間。
- 本輪涉及共用的 `Agent.swift`、`Controller.swift`、`Persistence.swift` 與 renderer patch。若需要重新審查整個變更，可執行 `/upbeat:verify osc7501-agent-status full`。

## 自動化檢查

- Gherkin 驅動、一般來源，5 個 E2E、13 個行為場景，無修改既有 feature 或 `.orig`。
- Beat schema 與 `lint-features --require-covered-by` 均退出 0。Schema 有一項活躍變更數量提醒。
- Core 行為測試 220/220 通過。本輪使用 Swift 測試，Python 用於 fixture 和 mock，Test Trust Audit 不適用。

- 完整 App 套件 `App/scripts/apptest.sh` 退出 0。Statusline 104/104，Codex 替代 session 綁定保留回合 ID 與開始時間。原 shell 收回前景及待發布完成取消的既有測試均通過。
- GPU 使用預設設定，39/39，55/55 輪採樣，220 次重繪正確，閒置 footprint 低點 163.3 → 116.9 MiB。F20 的八個背景工作區增加 8.6 MiB，低於 24 MiB 門檻，未保留 swap chain、Metal command queue 或影格。F25 的第二次至第六次關閉後由 163.0 增至 163.3 MiB，低於 8 MiB 門檻。先前 F20 的 +29.1 MiB 本輪未重現。
- `App/scripts/e2etest.sh` 退出 0，三組 Claude CLI 檢查為 11/11、13/13、63/63。原生狀態與 fallback 各 7/7，兩個指令均退出 0。
- `App/scripts/apptest.sh --agy-native` 執行三次。首次功能檢查 6/6、退出 0，退出清理報告隔離目錄非空；保留該次暫存資料後重跑，首次啟動檢查 0/2、退出 1（F27）；再次重跑 6/6、退出 0，清理也通過。功能流程在成功執行中涵蓋 OSC idle、核准等待、執行中與完成。
- App 與 CLI 輸出位於 `/tmp/osc7501-verify-r5/`，Core 位於 `/tmp/osc7501-verify-r5-core.log`。

## 結論

本輪有 2 項未結案的 CRITICAL（F4、F27）及 0 項 WARNING，驗證未通過。第 5 輪仍有 CRITICAL。處理這兩筆後，後續變更宜按 OSC 回合生命週期與真實 CLI 測試各自拆小。

## 第 5 輪修復紀錄

- **F4** 的修正讓 `SessionEnd` 解除 OSC 綁定時，保留同一前景程序的回報身分供後續 `clear` 核對。新增測試先重現 `clear` 漏寫時間界線，再確認修正後較早送出的 hook 無法重新綁定已結束的 session，程序退出後仍保有原結果與一筆完成通知。`App/scripts/apptest.sh --agents` 由 200 通過、1 失敗轉為 202/202 通過。
- **F27** 的測試在修正前無法處理早於 OSC 綁定的首次啟動畫面，真實 CLI 也停在配色選擇。修正後，測試能先操作辨識到的首次啟動畫面，並在確認 OSC idle 和本機 Gemini mock 後執行核准流程。`App/scripts/apptest.sh --agy-native` 用三個全新隔離設定各跑一次，三次皆 7/7、退出 0。第二次退出時有暫存目錄清理失敗，已移至這次的測試紀錄目錄。
- Core 220/220 通過。`App/scripts/e2etest.sh` 的 Claude CLI 三組檢查分別為 11/11、13/13、63/63，原生狀態和 fallback 各 7/7。測試輸出位於 `/tmp/lmux-osc7501-fix.QD1AuR/`。
