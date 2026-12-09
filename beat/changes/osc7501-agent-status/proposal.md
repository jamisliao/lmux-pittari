# OSC 7501 agent 狀態回報

## Why

lmux 已能接收 OSC 7501 回報，Codex CLI 也會直接採用這條路徑。Claude Code 和 Antigravity 預設會先查詢終端機能力，而 lmux 目前未回覆。以 Claude Code 為例，直接送出 `!` 指令或核准 Bash 後，可能在動作開始時沒有相應的 hook。lmux 現在會短暫檢查畫面上的執行提示。

## What Changes

- 回覆程式送出的 OSC 7501 能力查詢，讓支援查詢的 CLI 可以直接回報。
- 讓 Claude Code 和 Antigravity 的有效回報驅動終端機 tab 的狀態與通知。Hook 繼續提供 session 資料、回合內容與 agent 遙測。
- 保留未送出回報時的既有行為，涵蓋停用終端機標題的 Claude Code。Codex 維持既有的直接回報與共用 app-server session 配對。

## Impact

修改範圍涵蓋 Ghostty patch、lmux 的 OSC 路由、狀態整合與測試。使用者可在同一個 sidebar 看到三個 CLI 各自回報的狀態。安裝方式、CLI 啟動參數和使用者設定沿用現有行為。

[OSC 7501 規格](https://www.superlogical.com/rex/docs/build/program-status) · [Claude Code 發行說明](https://github.com/anthropics/claude-code/releases/tag/v2.1.295) · [Codex 實作](https://github.com/openai/codex/pull/52725) · [Antigravity 發行說明](https://antigravity.google/docs/changelog/)
