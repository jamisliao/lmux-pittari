---
change: worker-tab
date: 2026-12-24
sha: 86184fd
mode: full
round: 1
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
---

## Verify Report -- worker-tab

1 個 CRITICAL、7 個 WARNING、10 個 SUGGESTION。12 個場景都有連結的測試與實作；授權路徑的審查沒有找到漏洞。

### Summary
| Dimension | Status | Issues |
|---|---|---|
| Gherkin Quality | pass | 0 |
| Gherkin Coverage（1B、1C） | partial | 6 |
| Proposal Alignment | partial | 1 |
| Design Adherence | partial | 1 |
| Code Quality | partial | 10 |
| Living Docs Sync (advisory) | pass | 0 |

### Evidence Summary
| Gate | Status | Exit Code | Evidence |
|---|---|---|---|
| Automated Tests（`App/scripts/apptest.sh` 完整套件） | FAIL | 1 | 3811 行 PASS、2 行 FAIL，都在 `[statusline-telemetry]` |
| 失敗段落重跑（`--liquid-glass-telemetry` 5 次） | INCOMPLETE — 跑錯段落，不含失敗的兩項檢查 | 0 | 不能當作失敗檢查的證據；正確的旗標是 `--statusline` |
| lint-features --require-covered-by | PASS | 0 | 0 error、0 warning |
| lint-comments | PASS | 0 | 0 error、1 warning；工具不檢查 Swift，由審查 subagent 逐行看 185 行 |
| test-trust-audit | SKIPPED — 沒有 Python／pytest 改動 | - | - |
| scenario-check | SKIPPED — 選用檢查，沒有經核准的 scenario.mjs | - | - |

### CRITICAL
- **F1** [1C] 完整套件中偶發失敗：讓「取消後維持停止」的檢查不受時序影響，或找出計時被重啟的原因 -- `App/Sources/lmux-apptest/AgentHUDUITests.swift:700`
  - 第二個 FAIL（`AgentHUDUITests.swift:713`）沿用第一個檢查的 `stayedStopped`，是同一件事。
  - 更正：先前寫「單獨重跑 5 次都通過」不成立，那次重跑的段落不含這兩項檢查。本次 diff 沒有改這個測試檔，也沒有碰到相關函式。
  - 根本原因（修正時查明）：測試的假 codex 用 `#!/bin/sh`，macOS 會再 exec 一次真正的 shell。那一刻讀不到 argv，`foregroundIsCodex` 為 false，`.idle` 回報被忽略。改用 `#!/bin/bash` 後，200 次啟動的空窗從 199 次降為 0 次。

### WARNING
- **F2** [4] 只有第一個文字之前的 -- 才當選項結束符號，之後的原樣保留，並補一個未加引號的 CLI 測試 -- `App/Sources/lmux-cli/main.swift:576`
- **F3** [1B] 斷言 lmux read 的純文字與 --json 都不含 C1 與 DEL 控制字元 -- `App/Sources/lmux-apptest/WorkerTabsCLI.swift:82`
- **F4** [4] 寫明 list、wait、activate 不檢查 token，並區分沒有 token 與無效 token -- `App/Sources/LmuxUI/ControlServer.swift:12`
- **F5** [4] 更新 allowCrossPaneSend 與 allowExternalSend 的註解，列出各自實際控制的命令 -- `App/Sources/LmuxUI/Controller.swift:40`
- **F6** [4] 把「只能對自己送字」改成包含自己開的 Worker tab 的規則 -- `App/Sources/lmux-cli/main.swift:619`
- **F7** [4] 安全模型補上 Worker tab 歸屬、完整的外部受限命令與無效 token 規則 -- `CONTRIBUTING.md:51`
- **F8** [4] 把 send 的說明從 new-workspace 章節移到 send 章節結尾，與 HTML 和 llms-full.txt 一致 -- `docs/src/cli.md:40`
  - F2 是相容性回歸：`lmux send npm test -- --watch` 以前送出 `npm test -- --watch`，現在送出 `npm test --watch`。
  - F3：過濾只在 CLI 做，現有斷言只涵蓋 `list --json` 與 `send` 的錯誤訊息。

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

### Testing Context
- Drive mode: gherkin-driven；Run mode: full，round 1
- Config: testing.required = unset；Source: normal
- @e2e scenarios: 12；@behavior scenarios: 0；Modified files: 0

### Final Assessment
1 critical issue(s) found. Fix before archiving.
