# Proposal: inspector-terminal-cli

## Why

目前在 lmux 中央 **終端機 tab** 執行的 AI agent（Claude Code、Codex、**Antigravity**）無法讀取同一個 **workspace** 內 **Inspector 終端機** 的輸出與狀態，也無法送出指令或控制鍵（如 Ctrl-C）協助操作。使用者在右側跑 dev server、測試或長期指令時，必須手動複製貼上終端機內容給 agent，或請 agent 用一次性背景指令重跑，無法把 **Inspector 終端機** 當作人與 agent 共用的工作終端機。

## What Changes

1. 在 `lmux` 控制伺服器新增四個限定於同一 **workspace** 的指令：`inspector-status`、`inspector-open`、`inspector-read`、`inspector-send`。
2. 透過呼叫端 **終端機 tab** 的驗證憑證（`LMUX_PANE_NONCE`）強制綁定所屬 **workspace**，禁止跨 **workspace** 存取，且未驗證的外部呼叫仍受 `allowExternalSend` 控管。
3. 當 agent 送出指令或開啟 **Inspector 終端機** 且目前沒有啟動中的 shell 時，自動啟動 **Inspector 終端機**並展開 **右側 Inspector**（不搶走使用者目前的鍵盤焦點）。
4. 擴充終端機文字送出能力以支援常見控制鍵（Ctrl-C、Ctrl-D、Ctrl-Z、Esc），讓 agent 能中斷前景執行中的程式。
5. 當 **Inspector 終端機**處於密碼輸入（secure input）狀態時，拒絕讀取與送出輸入，避免洩漏密碼或誤送字元。
6. 在 `lmux` CLI 新增 `lmux inspector status|open|read|send` 子指令並更新 `skills/lmux/SKILL.md`，讓 agent 能直接發現與使用。

## Impact

- **受影響元件**：`LmuxTerminal`（`SurfaceView.sendText`）、`LmuxUI`（`InspectorControl`、`ControlServer`、`InspectorTerminal`）、`lmux-cli`（`main.swift`）、`skills/lmux/SKILL.md`、`lmux-apptest`（`InspectorTerminalControlTests`）。
- **既有行為相容性**：不改變手動開啟或 `⌥⌘B` 切換 **右側 Inspector** 的行為，也不放寬既有 `lmux send` 的跨 **終端機 tab** 限制。
- **安全性**：嚴格以來源 **終端機 tab** 所屬 **workspace** 為邊界，並在密碼輸入期間封鎖讀寫。
