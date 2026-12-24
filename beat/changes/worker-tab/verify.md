---
change: worker-tab
date: 2026-12-24
sha: c0febd2
mode: incremental
round: 2
base: 86184fd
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
  - { id: F10, severity: SUGGESTION, dimension: 1B, scenario: "已完成的互動式 Agent Worker tab 與已回到閒置 shell 的 Worker tab 可免強制安全關閉並回傳 session 資訊", file: "skills/lmux/SKILL.md:97", fix: "在場景或 design 與 docs/src/cli.md 註明 macOS 內建 bash 仍需 --force", status: open, reach: reachable }
  - { id: F11, severity: SUGGESTION, dimension: 1B, scenario: "Pane Tab Strip 與 Tab 子列為 Worker tab 顯示輕量圖示並在歸屬解除後回復一般終端機外觀", file: "App/Sources/lmux-apptest/WorkerTabsUI.swift:42", fix: "斷言 Worker tab 等待回應時，tab 列仍保留狀態燈", status: open, reach: reachable }
  - { id: F12, severity: SUGGESTION, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/WorkerTabsFocus.swift:19", fix: "用真正的待確認面板輸入欄檢查焦點，並補上底部玻璃膠囊或從 design 移除", status: open, reach: reachable }
  - { id: F13, severity: SUGGESTION, dimension: 2, scenario: "", file: "beat/changes/worker-tab/tasks.md:3408", fix: "由使用者對三個真實 agent 走查含還原對話，或在封存時明寫未驗證", status: open, reach: reachable }
  - { id: F14, severity: SUGGESTION, dimension: 3, scenario: "", file: "beat/changes/worker-tab/design.md:81", fix: "更新元件表、焦點函式名稱與測試策略，對齊實作的檔案", status: open, reach: reachable }
  - { id: F15, severity: SUGGESTION, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Controller.swift:1901", fix: "讓剩下的測試改呼叫 accessDenial，再刪掉 sendDenial", status: open, reach: reachable }
  - { id: F16, severity: SUGGESTION, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/InspectorControl.swift:91", fix: "inspector 的 status、read 與 send 提前檢查共用同一個含 asksForPassword 的判斷", status: open, reach: reachable }
  - { id: F17, severity: SUGGESTION, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Controller.swift:1892", fix: "補回一行理由：前景工作改變時 Inspector 的 tty 裝置編號不變", status: open, reach: reachable }
  - { id: F18, severity: SUGGESTION, dimension: 4, scenario: "", file: "docs/src/cli.md:98", fix: "在漏列的 wait 與外部限制說明補上 new-tab --cmd", status: open, reach: reachable }
  - { id: F19, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/Codex.swift:348", fix: "把 Codex.swift:348、Agents.swift:419 與 StatusLineTelemetryTests.swift:302 的假 codex 也改成 #!/bin/bash，避免同樣的偶發失敗", status: fixed, reach: reachable }
---

## Verify Report -- worker-tab（incremental，round 2）

0 個 CRITICAL、1 個 WARNING、10 個 SUGGESTION 開著。F1 到 F8 都由獨立子代理在程式碼或文件中確認已修正。

本次只看 86184fd..c0febd2 與相關的 4 個場景。其餘 8 個場景沒有重新閱讀，由完整測試套件涵蓋。

### Summary
| Dimension | Status | Issues |
|---|---|---|
| Gherkin Quality | pass | 0 |
| Gherkin Coverage（1B、1C） | partial | 4 |
| Proposal Alignment | partial | 1 |
| Design Adherence | partial | 1 |
| Code Quality | partial | 5 |
| Living Docs Sync (advisory) | pass | 0 |

### Evidence Summary
| Gate | Status | Exit Code | Evidence |
|---|---|---|---|
| Automated Tests（`App/scripts/apptest.sh` 完整套件） | PASS | 0 | 3817 行 PASS、0 行 FAIL。修正時的同一次執行，沒有重跑：該次開始後，範圍內的檔案都沒有再改 |
| lint-features --require-covered-by | PASS | 0 | 0 error、0 warning |
| lint-comments | PASS | 0 | 0 error、1 warning（既有）；工具不檢查 Swift，由子代理逐行看 15 行新增註解 |
| test-trust-audit | SKIPPED — 沒有 Python／pytest 改動 | - | - |
| scenario-check | SKIPPED — 選用檢查，沒有經核准的 scenario.mjs | - | - |

### CRITICAL
無。

### WARNING
- **F19** [4] 把 Codex.swift:348、Agents.swift:419 與 StatusLineTelemetryTests.swift:302 的假 codex 也改成 #!/bin/bash，避免同樣的偶發失敗 -- `App/Sources/lmux-apptest/Codex.swift:348`
  - 這三處與 F1 修正前的寫法相同，都是等 `foregroundIsCodex` 成立後才往下走。沒有實際觀察到它們失敗。

### SUGGESTION
- **F9** [1B] 讀取跑著假 agent 的 Worker tab，斷言 agent、session、running 的實際值 -- `App/Sources/lmux-apptest/WorkerTabsRead.swift:51`
- **F10** [1B] 在場景或 design 與 docs/src/cli.md 註明 macOS 內建 bash 仍需 --force -- `skills/lmux/SKILL.md:97`
- **F11** [1B] 斷言 Worker tab 等待回應時，tab 列仍保留狀態燈 -- `App/Sources/lmux-apptest/WorkerTabsUI.swift:42`
- **F12** [1C] 用真正的待確認面板輸入欄檢查焦點，並補上底部玻璃膠囊或從 design 移除 -- `App/Sources/lmux-apptest/WorkerTabsFocus.swift:19`
- **F13** [2] 由使用者對三個真實 agent 走查含還原對話，或在封存時明寫未驗證 -- `beat/changes/worker-tab/tasks.md:3408`
- **F14** [3] 更新元件表、焦點函式名稱與測試策略，對齊實作的檔案 -- `beat/changes/worker-tab/design.md:81`
- **F15** [4] 讓剩下的測試改呼叫 accessDenial，再刪掉 sendDenial -- `App/Sources/LmuxUI/Controller.swift:1901`
- **F16** [4] inspector 的 status、read 與 send 提前檢查共用同一個含 asksForPassword 的判斷 -- `App/Sources/LmuxUI/InspectorControl.swift:91`
- **F17** [4] 補回一行理由：前景工作改變時 Inspector 的 tty 裝置編號不變 -- `App/Sources/LmuxUI/Controller.swift:1892`
- **F18** [4] 在漏列的 wait 與外部限制說明補上 new-tab --cmd -- `docs/src/cli.md:98`

+4 suggestions not recorded（第 2 輪不收新的 SUGGESTION）：
- 純文字 `read` 測試沒有斷言畫面真的含有 DEL；C1 會被 Ghostty 丟棄，只有 `--json` 測試驗得到。
- 文件沒有說明：`--` 在文字中間時，後面的 `--pane ID` 仍會當成選項。
- `CONTRIBUTING.md:48` 說由 `--security` 檢查，但 Worker tab 的規則是由 `--worker-tabs` 檢查。
- `App/README.md:253` 仍寫「no valid token」。

### 已修正
- **F1** [1C] 完整套件中偶發失敗：讓「取消後維持停止」的檢查不受時序影響，或找出計時被重啟的原因 -- `App/Sources/lmux-apptest/AgentHUDUITests.swift:700`
- **F2** [4] 只有第一個文字之前的 -- 才當選項結束符號，之後的原樣保留，並補一個未加引號的 CLI 測試 -- `App/Sources/lmux-cli/main.swift:576`
- **F3** [1B] 斷言 lmux read 的純文字與 --json 都不含 C1 與 DEL 控制字元 -- `App/Sources/lmux-apptest/WorkerTabsCLI.swift:82`
- **F4** [4] 寫明 list、wait、activate 不檢查 token，並區分沒有 token 與無效 token -- `App/Sources/LmuxUI/ControlServer.swift:12`
- **F5** [4] 更新 allowCrossPaneSend 與 allowExternalSend 的註解，列出各自實際控制的命令 -- `App/Sources/LmuxUI/Controller.swift:40`
- **F6** [4] 把「只能對自己送字」改成包含自己開的 Worker tab 的規則 -- `App/Sources/lmux-cli/main.swift:619`
- **F7** [4] 安全模型補上 Worker tab 歸屬、完整的外部受限命令與無效 token 規則 -- `CONTRIBUTING.md:51`
- **F8** [4] 把 send 的說明從 new-workspace 章節移到 send 章節結尾，與 HTML 和 llms-full.txt 一致 -- `docs/src/cli.md:40`

### Convergence
- 開著的 finding 從 18 個降為 11 個，沒有發散。
- 沒有開著的 CRITICAL，已收斂。

### Testing Context
- Drive mode: gherkin-driven；Run mode: incremental，round 2，base 86184fd
- Config: testing.required = unset；Source: normal
- @e2e scenarios: 12（本輪重新驗證 4 個）；@behavior scenarios: 0；Modified files: 0

### Final Assessment
No critical issues. 1 warning(s) to consider. Ready for archive. 真實 agent 走查（F13）仍未驗證。
