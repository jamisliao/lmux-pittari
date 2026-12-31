# 功能規格（living documentation）

| capability | 內容 |
|---|---|
| [agent-hud](agent-hud/README.md) | 底部狀態列與 Inspector 的 Agent HUD 遙測：Claude / Codex 配額與重置倒數、零輪詢更新 |
| [agent-state](agent-state/README.md) | 每個 tab 的 agent 狀態，涵蓋 OSC 7501、Claude 本地 shell 指令、等待回應、壓縮與背景子 agent |
| [agy-cli-support](agy-cli-support/README.md) | Antigravity (`agy` CLI) 一等公民整合：生命週期 Hook、狀態、通知與重啟復原 |
| [notification-bar](notification-bar/README.md) | sidebar 底部的通知 bar：通知卡片、反白 focused tab 的通知 |
| [liquid-glass](liquid-glass/README.md) | 原生工作台、Agent 遙測與雙主題 UI 原型 |
| [preview](preview/README.md) | 預覽 tab：⌘-click 終端機裡的 `.md`／`.html`／純文字檔路徑，在 lmux 裡顯示並自動更新 |
| [session-scoped-hooks](session-scoped-hooks/README.md) | [Claude Code hook](session-scoped-hooks/session-scoped-hooks.feature)的 tab 啟動、安裝與全域 hook 遷移 |
| [sidebar-tab-tree](sidebar-tab-tree/README.md) | 在 sidebar 展開 workspace 的 tab：顯示每個 tab 的類型、標題與 agent 狀態，點一下切換或關閉 |
| [inspector-ask](inspector-ask/README.md) | 右側 Inspector 原生 SwiftUI 待確認面板、零 Token Session 上下文補充與 `lmux ask` CLI |
| [inspector-terminal](inspector-terminal/README.md) | 右側 Inspector 終端機的伴隨 shell 與 workspace 範圍 `lmux inspector` CLI |
| [inspector-read-redaction](inspector-read-redaction/README.md) | Inspector 終端機讀取時的本機雙層脫敏、降級提示與原文選項 |
| [session-command-dock](session-command-dock/README.md) | 中央終端機底部三圖示玻璃膠囊：Claude Code 單擊指令交接、Beat Handoff 複製、Inspector 終端機與 Session 文件捷徑 |
| [titlebar-chip-and-worktree-tabs](titlebar-chip-and-worktree-tabs/README.md) | 標題列資訊膠囊依內容展開與 linked worktree 終端機 tab 自動以 worktree 名稱命名 |
| [worker-tab](worker-tab/README.md) | AI agent 在同一個 workspace 背景派出並管理 Worker tab：等待、讀取、送字、關閉，單層歸屬與隔離 |
| [workspace-digest](workspace-digest/README.md) | 本機 Apple Intelligence 工作區脈絡總結與對話脈絡小塊 |

用詞見 [`GLOSSARY.md`](../../GLOSSARY.md)。已封存的 change 在 `../changes/archive/`。

### 本次同步的功能規格

- [開啟選單](preview/open-menu.feature)
- [原生 Liquid Glass 工作台](liquid-glass/liquid-glass-app.feature)
- [Liquid Glass UI 原型](liquid-glass/liquid-glass-redesign-mockup.feature)
- [OSC 7501 狀態回報](agent-state/osc7501-agent-status.feature)
- [Claude Code 本地 shell 指令狀態](agent-state/claude-shell-mode-status.feature)
- [Inspector 終端機 CLI 與 agent 控制](inspector-terminal/inspector-terminal-cli.feature)
- [Inspector 終端機讀取脫敏](inspector-read-redaction/inspector-read-redaction.feature)
- [Worker tab 分工與歸屬](worker-tab/worker-tab.feature)
