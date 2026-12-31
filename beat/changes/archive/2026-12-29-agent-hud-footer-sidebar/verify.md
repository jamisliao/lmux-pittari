---
change: agent-hud-footer-sidebar
date: 2026-12-02
sha: a54e75c
mode: incremental
round: 11
base: a54e75c
findings:
  - { id: F1, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:151", fix: "依 OSC 回合保留開始與結束時間，並用實際共用綁定器測試綁定等待期間取消後送達的 Hook。", status: fixed }
  - { id: F2, severity: WARNING, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Model.swift:119", fix: "用實際的回合完成或中斷記錄結束時間，並驗證回答權限確認後同一回合繼續計時。", status: fixed, reach: reachable }
  - { id: F3, severity: WARNING, dimension: 4, scenario: "重新綁定後收到舊 session 的用量", file: "App/Sources/LmuxUI/MessageActions.swift:368", fix: "在更新讀取標記前核對遙測 generation，並測試改綁前的讀取包含改綁後才追加的有效配額。", status: fixed, reach: reachable }
  - { id: F4, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/AgentTelemetryStore.swift:170", fix: "在同一 rollout 與綁定內用行位移區分時間戳相同的配額回報。", status: fixed, reach: reachable }
  - { id: F5, severity: WARNING, dimension: 4, scenario: "依子 agent 顯示狀態、耗時和 token", file: "App/Sources/LmuxUI/AgentHUDSource.swift:106", fix: "區分讀取中與讀取成功，允許有效綁定下後續的 Stop 重試未讀到資料的子 agent。", status: fixed, reach: reachable }
  - { id: F6, severity: WARNING, dimension: 1C, scenario: "同帳號的不同配額群組各自顯示用量", file: "App/Sources/lmux-apptest/AgentHUDUITests.swift:67", fix: "讓兩份不同配額群組的 Codex rollout fixture 經正式遙測入口進入掛載的 App，並各自驗證比例與倒數。", status: fixed, reach: reachable }
  - { id: F7, severity: WARNING, dimension: 1C, scenario: "等待新事件時倒數從既有資料更新", file: "App/Sources/lmux-apptest/AgentHUDUITests.swift:100", fix: "在掛載的 App 中加入執行中的子 agent，驗證安靜期間耗時隨共用時鐘前進且 I/O 計數維持不變。", status: fixed, reach: reachable }
  - { id: F8, severity: WARNING, dimension: 1C, scenario: "切換帳號後等待新帳號的用量", file: "App/Sources/lmux-apptest/StatusLineTelemetryTests.swift:185", fix: "經 Controller 送入實際 Codex 認證狀態事件，驗證舊配額隱藏、收到新的 rollout 回報後才恢復。", status: fixed, reach: reachable }
  - { id: F9, severity: SUGGESTION, dimension: 1A, scenario: "切換終端機 tab 時顯示對應的活動", file: "beat/changes/agent-hud-footer-sidebar/features/agent-hud.feature:23", fix: "明訂 Footer 顯示活動，Inspector 顯示活動及工具記錄。", status: fixed, reach: reachable }
  - { id: F10, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/InspectorTerminalInteractionTests.swift:261", fix: "診斷完整回歸中開啟 Inspector 到互動 shell 就緒的路徑，並驗證就緒與關閉檢查能在完整 App 回歸穩定通過。", status: fixed }
  - { id: F11, severity: CRITICAL, dimension: 3, scenario: "切換帳號後等待新帳號的用量", file: "App/Sources/LmuxUI/Agent.swift:659", fix: "收到 Codex 認證事件時使舊配額綁定失效，並驗證新帳號回報較早的重置時間後仍可顯示用量。", status: fixed }
  - { id: F12, severity: CRITICAL, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:458", fix: "辨識權限選單尚未結束時的中斷資格，並測試方向鍵後按 Escape 或 Ctrl+C 可停止 HUD 計時。", status: fixed }
  - { id: F13, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/InspectorTerminalFocusTests.swift:131", fix: "確認 Inspector 啟動按鈕在完整回歸中能成功掛載 shell，並保留啟動後立即輸入的焦點檢查。", status: fixed }
  - { id: F14, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/P2Tests.swift:1717", fix: "重現完整回歸中的 Rewind 延遲，定位耗時階段並驗證符合一秒上限。", status: fixed }
  - { id: F15, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/AgentHUDUITests.swift:372", fix: "先確認 OSC-only Codex 工作回報被接受且 HUD 已開始計時，再驗證離開後停止計時。", status: fixed }
  - { id: F16, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Rewind.swift:487", fix: "Rewind 確認 Claude 回到提示符後結束仍在計時的 HUD，並用權限回覆後暫時閒置的 spinner fixture 驗證。", status: fixed }
  - { id: F17, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/Regressions.swift:84", fix: "重現 Codex 還原後缺少 hooks 信任提示，核對提示排程、前景程序就緒時間與提示觀察時點。", status: fixed }
  - { id: F18, severity: CRITICAL, dimension: 4, scenario: "", file: "App/scripts/apptest.sh:50", fix: "以測試專用的外層 TMPDIR 重跑清理檢查，避免把共用目錄內其他執行建立的資料算成 App 殘留。", status: fixed }
  - { id: F19, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:172", fix: "只在確定配對的 Codex 綁定交接保留 OSC 時間，並驗證清除狀態後延遲 Hook 不會重啟計時。", status: fixed }
  - { id: F20, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/InspectorTerminalPreviewTests.swift:118", fix: "重跑 Inspector Markdown 預覽並確認掛載後能觀察到 fixture 的標題。", status: fixed }
  - { id: F21, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Agent.swift:1155", fix: "以發送者的時間戳判斷 Hook 生命週期順序，保留手動 Clear Status 的本機門檻，並加入先送達舊 SessionEnd 再處理有效新 SessionStart 的測試。", status: fixed }
---

# Agent HUD 驗證報告

第十一輪增量驗證以 `a54e75c` 為基準。兩名獨立審查者核對工作樹中的 Claude Hook 生命週期修正、F21 回歸案例與相關規格。用量來源、版面和子 agent 等未受程式差異影響的規格審查沿用前一輪。Core 與 App 已重跑。受測版本為 `a54e75c` 加上 `App`、`Core` 的未提交差異，差異 SHA-256 為 `085d6c6e95330734bcc74547187844de57bfee389e49913b3d2e4a1216e87dc0`。

| 維度 | 結果 |
| --- | --- |
| 1 Gherkin 與測試 | 送入已排隊的 SessionEnd 及較新 SessionStart 的新增案例通過，原先失敗的 socket 整合案例也通過。 |
| 2 提案與任務 | 33/33 項已勾選。獨立審查核對 Claude Hook 綁定和 status line 用量來源。 |
| 3 設計 | 事件門檻依發送時間單調推進。手動 Clear Status 保留本機操作時間門檻。 |
| 4 程式碼 | 兩名 reviewer 確認 F21 已修正，沒有新增必修。 |
| 5 常設文件 | 私有方法內部調整沿用既有詞彙和 ADR 0004。 |

## 已修正

**F21**。SessionEnd 依有效的 Hook 發送時間推進門檻，稍後發送的新 SessionStart 可以建立綁定。新增案例觀察到新 session 為 `after-clear`，原始 socket 回歸觀察到 `cleared`。[生命週期門檻](../../../App/Sources/LmuxUI/Agent.swift#L1154) [排隊事件測試](../../../App/Sources/lmux-apptest/StatusLineTelemetryTests.swift#L129) [Socket 整合測試](../../../App/Sources/lmux-apptest/Tests.swift#L352)

增量審查另有既有行為與測試強度的建議。重用同一 session ID 時，晚到的舊 SessionEnd 仍能清除新綁定。新增測試也可再斷言中途解綁。兩項均未列入本輪 findings 計數。

| 檢查 | 結果 |
| --- | --- |
| Core 行為測試 | 325/325，結束碼 0。 |
| App 行為與端到端回歸 | 結束碼 0。主階段 525/525，HUD 91/91，遙測 107/107，Antigravity 74/74，OSC 85/85，Inspector Markdown 預覽 11/11。暫存、shell history 與視窗清理全部通過。 |
| 略過的 App 階段 | `--big` 與 `--gpu-idle`。 |
| Beat schema 與功能 lint | 零錯誤。另有既有 active changes 提示及 11 則 Swift 測試檔分類提示。 |

## 判定

`passed`，0 項必修、0 項列入計數的警告。F21 已結案。
