---
change: worker-tab
date: 2026-12-24
sha: 852c88f
mode: incremental
round: 4
base: c0f1488
findings:
  - { id: F1, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/AgentHUDUITests.swift:700", fix: "完整套件中偶發失敗：讓「取消後維持停止」的檢查不受時序影響，或找出計時被重啟的原因", status: fixed }
  - { id: F2, severity: WARNING, dimension: 4, scenario: "父 tab 讀取背景 Worker tab 的終端畫面並可送出後續輸入與控制鍵", file: "App/Sources/lmux-cli/main.swift:576", fix: "只有第一個文字之前的 -- 才當選項結束符號，之後的原樣保留，並補一個未加引號的 CLI 測試", status: fixed, reach: reachable }
  - { id: F3, severity: WARNING, dimension: 1B, scenario: "父 tab 讀取背景 Worker tab 的終端畫面並可送出後續輸入與控制鍵", file: "App/Sources/lmux-apptest/WorkerTabsCLI.swift:82", fix: "斷言 lmux read 的純文字與 --json 都不含 C1 與 DEL 控制字元", status: fixed, reach: reachable }
  - { id: F4, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/ControlServer.swift:12", fix: "寫明 list、wait、activate 不檢查 token，並區分沒有 token 與無效 token", status: fixed, reach: reachable }
  - { id: F5, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Controller.swift:40", fix: "更新 allowCrossPaneSend 與 allowExternalSend 的註解，列出各自實際控制的命令", status: fixed, reach: reachable }
  - { id: F6, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/lmux-cli/main.swift:619", fix: "把「只能對自己送字」改成包含自己開的 Worker tab 的規則", status: fixed, reach: reachable }
  - { id: F7, severity: WARNING, dimension: 4, scenario: "", file: "CONTRIBUTING.md:51", fix: "安全模型補上 Worker tab 歸屬、完整的外部受限命令與無效 token 規則", status: fixed, reach: reachable }
  - { id: F8, severity: WARNING, dimension: 4, scenario: "", file: "docs/src/cli.md:40", fix: "把 send 的說明從 new-workspace 章節移到 send 章節結尾，與 HTML 和 llms-full.txt 一致", status: fixed, reach: reachable }
  - { id: F9, severity: SUGGESTION, dimension: 1B, scenario: "父 tab 讀取背景 Worker tab 的終端畫面並可送出後續輸入與控制鍵", file: "App/Sources/lmux-apptest/WorkerTabsRead.swift:51", fix: "讀取跑著假 agent 的 Worker tab，斷言 agent、session、running 的實際值", status: open, reach: reachable }
  - { id: F10, severity: SUGGESTION, dimension: 1B, scenario: "已完成的互動式 Agent Worker tab 與已回到閒置 shell 的 Worker tab 可免強制安全關閉並回傳 session 資訊", file: "skills/lmux/SKILL.md:97", fix: "在場景或 design 與 docs/src/cli.md 註明 macOS 內建 bash 仍需 --force", status: fixed, reach: reachable }
  - { id: F11, severity: SUGGESTION, dimension: 1B, scenario: "Pane Tab Strip 與 Tab 子列為 Worker tab 顯示輕量圖示並在歸屬解除後回復一般終端機外觀", file: "App/Sources/lmux-apptest/WorkerTabsUI.swift:42", fix: "斷言 Worker tab 等待回應時，tab 列仍保留狀態燈", status: open, reach: reachable }
  - { id: F12, severity: SUGGESTION, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/WorkerTabsFocus.swift:19", fix: "用真正的待確認面板輸入欄檢查焦點，並補上底部玻璃膠囊或從 design 移除", status: open, reach: reachable }
  - { id: F13, severity: SUGGESTION, dimension: 2, scenario: "", file: "beat/changes/archive/2026-12-28-worker-tab/tasks.md:3408", fix: "由使用者對三個真實 agent 走查含還原對話，或在封存時明寫未驗證", status: fixed, reach: reachable }
  - { id: F14, severity: SUGGESTION, dimension: 3, scenario: "", file: "beat/changes/archive/2026-12-28-worker-tab/design.md:100", fix: "測試策略補上實際的 WorkerTabs*.swift 分檔（元件表與焦點函式名稱已更新）", status: open, reach: reachable }
  - { id: F15, severity: SUGGESTION, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Controller.swift:1903", fix: "讓剩下的測試改呼叫 accessDenial，再刪掉 sendDenial", status: fixed, reach: reachable }
  - { id: F16, severity: SUGGESTION, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/InspectorControl.swift:91", fix: "inspector 的 status、read 與 send 提前檢查共用同一個含 asksForPassword 的判斷", status: fixed, reach: reachable }
  - { id: F17, severity: SUGGESTION, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Controller.swift:1894", fix: "補回一行理由：前景工作改變時 Inspector 的 tty 裝置編號不變", status: fixed, reach: reachable }
  - { id: F18, severity: SUGGESTION, dimension: 4, scenario: "", file: "docs/src/cli.md:98", fix: "在漏列的 wait 與外部限制說明補上 new-tab --cmd", status: fixed, reach: reachable }
  - { id: F19, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/Codex.swift:348", fix: "把 Codex.swift:348、Agents.swift:419 與 StatusLineTelemetryTests.swift:302 的假 codex 也改成 #!/bin/bash，避免同樣的偶發失敗", status: fixed, reach: reachable }
  - { id: F20, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/WorkspaceDigestRuntimeTests.swift:675", fix: "workspace-digest 15 項與 liquid-glass-telemetry 1 項失敗；main（a015208）在同一台電腦有相同失敗，與本 change 無關，需另外處理測試對 macOS 輔助使用狀態的依賴，或由人標記 wontfix。2026-12-28 使用者標記 wontfix：main 有相同的 16 項失敗，另外處理", status: wontfix }
---

## Verify Report -- worker-tab（incremental，round 4）

沒有開著的 CRITICAL。完整測試有 16 項失敗（F20），main 有完全相同的失敗，不是本 change 造成；使用者於 2026-12-28 標記 wontfix。本 change 的程式與規格審查沒有 CRITICAL。

本次看 c0f1488..852c88f。兩位獨立子代理先審 f7d2865 加上當時 staged 的文件，再補審 852c88f。沒有完整重讀的場景：「new-tab 拒絕無效目錄…」、「父 tab 未指定 cwd…」，以及送字與密碼拒絕的 WorkerTabsSend.swift；這些由完整測試中的 worker-tabs 測試涵蓋，該段全部通過。

### Summary
| Dimension | Status | Issues |
|---|---|---|
| Gherkin Quality | pass | 0 |
| Gherkin Coverage（1B、1C） | partial | 4（F9、F11、F12、F20） |
| Proposal Alignment | pass | 0 |
| Design Adherence | partial | 1（F14） |
| Code Quality | pass | 0（另有未列入的項目，見 Convergence） |
| Living Docs Sync (advisory) | pass | 0 |

### Evidence Summary
| Gate | Status | Exit Code | Evidence |
|---|---|---|---|
| Automated Tests（`App/scripts/apptest.sh` 完整套件，f7d2865 的程式） | FAIL | 1 | 3811 行 PASS、17 行 FAIL（16 項檢查加 1 行彙總）；worker-tabs 全部通過。之後 852c88f 只改一行 Swift 註解與文件，編譯通過，沒有重跑完整套件 |
| 失敗的兩組單獨重跑（852c88f） | FAIL | 1 | workspace-digest 15 項、liquid-glass-telemetry 1 項，與完整套件相同 |
| 同兩組在 main（a015208） | FAIL | 1 | 失敗的 16 項與上一列逐行相同 |
| validate-beat、lint-features --require-covered-by、lint-comments | PASS | 0 | 0 error；2 個既有 warning |
| test-trust-audit | SKIPPED — 沒有 Python／pytest 改動 | - | - |
| scenario-check | SKIPPED — 選用檢查，沒有經核准的 scenario.mjs | - | - |

### CRITICAL
- **F20** [1C] 完整測試有 16 項檢查失敗 -- `App/Sources/lmux-apptest/WorkspaceDigestRuntimeTests.swift:675`
  - 本 change 沒有改這些測試檔，main 也有相同失敗。
  - 同一天重開機（16:05）之前，f7d2865 的完整套件通過這 16 項，當時唯一的失敗是暫存目錄檢查，這次已通過。
  - 推論（未證實）：測試透過輔助使用介面讀畫面文字，而重開機後 `ApplicationAccessibilityEnabled` 為 0，所以讀到空的內容。

### WARNING
無。

### SUGGESTION
- **F9** [1B] 讀取跑著假 agent 的 Worker tab，斷言 agent、session、running 的實際值 -- `App/Sources/lmux-apptest/WorkerTabsRead.swift:51`
- **F11** [1B] 斷言 Worker tab 等待回應時，tab 列仍保留狀態燈 -- `App/Sources/lmux-apptest/WorkerTabsUI.swift:42`
- **F12** [1C] 用真正的待確認面板輸入欄檢查焦點，並補上底部玻璃膠囊或從 design 移除 -- `App/Sources/lmux-apptest/WorkerTabsFocus.swift:19`
- **F14** [3] 測試策略補上實際的 WorkerTabs*.swift 分檔 -- `beat/changes/archive/2026-12-28-worker-tab/design.md:100`

### 已修正
- 本輪確認：F10、F13、F15、F16、F17、F18。F13 以「在 tasks.md 明寫未驗證」的方式結案。
- 先前已確認：F1 到 F8、F19。

### 仍未驗證
- 在真實視窗的搜尋列打字時，焦點與畫面不動（`tasks.md` Task 24 Step 3 未勾選）。
- Codex Worker tab 的 session 還原；只測過一般 Codex 分頁的 session。

### Convergence
- Round 4 只記錄 CRITICAL 與重查結果。未列入的新項目：1 個 WARNING（`skills/lmux/SKILL.md:114` 沒說明 new-workspace 的 Codex 可能停在 server 選單）、3 個 SUGGESTION（`docs/src/cli.md:109` 列出不存在的 activate 子指令、`tasks.md:18` 等處的舊約束、`docs/agents.md:92` 等文件的 Codex 範例沒有旗標）。
- 開著的 finding 從 10 個降為 5 個，沒有發散。

### Testing Context
- Drive mode: gherkin-driven；Run mode: incremental，round 4，base c0f1488
- Config: testing.required = unset；Source: normal
- @e2e scenarios: 12；@behavior scenarios: 0；Modified files: 0

### Final Assessment
完整測試仍是 FAIL（F20）。使用者於 2026-12-28 依 main 的相同失敗標記 wontfix，並同意在真實視窗走查未做的情況下封存。封存前另以 05c81f4 補上 `skills/lmux/SKILL.md` 的 Codex 選單提醒，該 commit 未經子代理審查。
