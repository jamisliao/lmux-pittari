---
change: osc7501-agent-status
date: 2026-12-10
sha: 8f2f4fe
mode: incremental
round: 2
base: 1675cbc
findings:
  - { id: F1, severity: CRITICAL, dimension: 3, scenario: "Claude 主回合完成後仍有背景子 agent", file: "App/Sources/LmuxUI/Agent.swift:1060", fix: "協調未收到開始 hook 的回合與晚到的背景 Stop，確保最後一個背景工作結束時只發布一次完成。", status: fixed }
  - { id: F2, severity: CRITICAL, dimension: 3, scenario: "agent 在退出前送出的結尾回報仍可完成回合", file: "App/Sources/LmuxUI/Agent.swift:1205", fix: "保留已確認結果的執行來源跨越 clear、SessionEnd 及 shell 標題清理，並在後續工作接手時撤銷舊結尾資格。", status: fixed }
  - { id: F3, severity: CRITICAL, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1293", fix: "偵測沒有標題變更或 hook 的前景群組換手，並限制 SessionEnd 只清理原執行的綁定。", status: fixed }
  - { id: F4, severity: CRITICAL, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:243", fix: "讓回合邊界只向前移，在確認取消或 Clear Status 後拒絕較早的 hook 與 OSC 回報。", status: fixed }
  - { id: F5, severity: CRITICAL, dimension: 3, scenario: "未回報進行中仍可辨認第二次核准", file: "App/Sources/LmuxUI/Agent.swift:947", fix: "讓第二個獨立核准請求發出 lmux wait 可觀察的狀態事件。", status: fixed }
  - { id: F6, severity: CRITICAL, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1138", fix: "保留用量限制期間到達的有效完成回報，並在符合既有規則的主回合事件解除限制時補發布。", status: fixed }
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
  - { id: F20, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/GpuIdle.swift:440", fix: "重現八個背景 workspace 的閒置記憶體量測並確認超出預算的來源。", status: fixed }
  - { id: F21, severity: CRITICAL, dimension: 2, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1055", fix: "為已取得有效 OSC done 但遺漏 Stop 的回合提供有界的完成路徑，同時保留 hook 已確認的背景工作。", status: fixed }
  - { id: F22, severity: WARNING, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1138", fix: "保留壓縮期間到達的完成回報，並在符合既有規則的壓縮結束事件後發布一次。", status: fixed, reach: reachable }
  - { id: F23, severity: WARNING, dimension: 5C, scenario: "", file: "Core/Sources/LmuxHooks/AgentState.swift:434", fix: "更新 LmuxHooks README，說明 App 如何呼叫 PaneAgent 的用量限制解除 API。", status: fixed, reach: reachable }
---

# OSC 7501 增量驗證

第 2 輪驗證涵蓋 `1675cbc..8f2f4fe`。兩位獨立審查者重查前一輪發現，以及這次改動涉及的 hook 與 OSC 排序、前景換手、退出、通知、CLI 等待與 App 測試。OSC 能力協商及 Codex 專屬規格沿用第一輪的完整審查，自動化測試仍整套重跑。共用的 `Agent.swift`、`Model.swift` 和 `AgentState.swift` 也影響既有 hook 與 fallback，如需重審所有情境，可另執行 `/upbeat:verify osc7501-agent-status full`。

| 驗證面向 | 結果 |
| --- | --- |
| Gherkin | 本輪範圍內品質檢查通過。F9 的通知細節補入測試仍有缺口 |
| 提案 | 已收到 OSC 完成的回合若遺漏 Stop，可能無法發布完成 |
| 設計 | 背景工作、退出、前景換手、取消與用量限制仍有部分事件順序會失效 |
| 程式碼 | Antigravity 背景工作、Clear Status 去重、失敗通知去重及 Rewind 定位通過複查。畫面 fallback 仍可能沿用前一回合資料 |
| 維護文件 | App README 已更新，LmuxHooks README 尚缺新增的公開方法 |

## 重大問題

- **F1 · OSC 先完成、背景 Stop 晚到。** 有 hook session、由 OSC 開始的 Claude 回合在 1.5 秒後先通知完成。首次揭露背景工作清單的 Stop 若再晚到，pane 會回到執行中，最後一個背景工作結束時已沒有可發布的完成結果。
- **F2 · 退出清理抹掉完成。** 若 shell 取回前景後先處理已歸屬的完成，後到的標題更新或 SessionEnd 可能清除這筆已確認的結果。先收到 OSC `clear` 再收到 SessionEnd 也有同樣問題。
- **F3 · 前景換手未完整隔離。** 舊程序掛起且 shell 沒有改標題時，pane 可繼續顯示舊狀態。新同名程序已用 OSC 回報執行中、SessionStart 尚未抵達時，上一個執行的 SessionEnd 也可能清掉新綁定。
- **F4 · 晚到事件跨回合或取消邊界。** 舊 `UserPromptSubmit` 可把回合邊界往回推。取消前已排隊的 OSC，或 Clear Status 後新綁定建立前抵達的舊 Stop，也可能恢復已清除的狀態。
- **F6 · 用量限制期間遺失完成。** 有效 OSC `done` 若先於解除限制的 hook 抵達，可能被丟掉。即使已暫存，若由工具 hook 解除限制，仍沒有嘗試發布。
- **F21 · 遺漏 Stop 後無法完成。** 觀察到 prompt 或 PreInvocation 後，如果該回合的 Stop 遺漏，有效 OSC `done` 無限等待，隨後的 `idle` 也無法解除執行中。

## 警告

- **F9 · 通知補入細節。** 現有測試先擷取已補好文字的通知，再測試重送相同 Stop。首次把 hook 細節補入已發布的基本通知時，仍缺少通知識別碼、時間、已讀狀態與桌面通知筆數的驗證。
- **F16 · 畫面 fallback 先更新狀態。** `lmux send` 先由畫面判定為執行中時，後到的 OSC `working` 可跳過回合重設，沿用舊的 Stop、失敗通知或交接資料。本輪確認有正常入口可觸發，保留原 ID 並提升為可達警告。
- **F22 · 壓縮後未重試完成。** 壓縮期間到達的 OSC 完成可能遺失，壓縮解除後也不一定會重試發布。
- **F23 · LmuxHooks README。** 新增由 App 跨模組呼叫的用量限制解除方法，模組文件未記錄。

F5、F7、F8、F10–F15 的既有修正通過複查。F8 使用真實 Antigravity CLI 與本機模擬服務驗證單次核准流程，沒有修改 OSC 預設值。

## 自動化檢查

- Gherkin 驅動，一般來源，要求測試。5 個 E2E 與 13 個行為情境，無受修改的既有 feature 或 `.orig` 檔案。
- Beat change validator 與 Gherkin lint 均通過。前者有一項活躍變更數量提醒。
- Core 行為測試通過 220/220。
- Test Trust Audit 不適用，測試主體為 Swift，Python 僅用於 fixture。
- App 全套行為測試退出碼 0。第一輪的兩項淺色模式檢查與 Ghostty hook 遷移預覽均通過（F17–F19）。
- GPU 閒置 37/37。八個背景 workspace 的 footprint 增加 10.1 MiB，低於每個 3 MiB 的門檻。55 輪取樣完成，背景 pane 沒有殘留 swap chain、Metal command queue 或畫面（F20）。
- Claude Code 2.1.333 離線 E2E 通過。預設套件 87/87，原生 OSC 與 fallback 模式各 7/7。
- 實際 Antigravity CLI 以本機 Gemini mock 完成 OSC 協商、單次工具核准、恢復執行與完成，通過 6/6（F8）。

本輪結果為 `issues-found`，共 6 項重大問題、4 項警告，維持 `phase: verify`。

## Apply 重跑紀錄

- F2–F4 的回歸測試涵蓋已確認的完成跨越退出清理、無輸出的前景換手、同名新程序接手後的舊 SessionEnd、以及取消或 Clear Status 前送出的事件。
- F6 與 F22 的回歸測試涵蓋先收到完成，再由工具 hook 或壓縮結束解除等待。
- F9 與 F16 的回歸測試涵蓋已發布通知第一次補入細節，以及 `lmux send` 的畫面判定先於 OSC。
- F21 的回歸測試一併覆蓋遺漏 Stop 且 OSC 只回報 done，以及隨後再收到 idle 的順序。
- F1 的回歸測試涵蓋子 agent 的 Stop 先於主回合 Stop 送達。來自主回合較早時間點的清單會保留仍在執行的子 agent，最後一個子 agent 結束時只發布一次完成。
- F1 新增 3 秒後才收到主回合 Stop 的回歸案例。Claude 已有 hook session、當前回合只由 OSC 辨識開始時，回歸測試驗證 `lmux wait` 能先完成，通知等到主回合 Stop 確認，或等最後一個背景子 agent 結束。已收到開始 hook 的 F9／F21 回合仍保留基本通知備援。
