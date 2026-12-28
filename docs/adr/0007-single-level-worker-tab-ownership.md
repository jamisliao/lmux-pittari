---
status: accepted
date: 2026-12-23
source: beat/changes/archive/2026-12-28-worker-tab
---

# Worker Tab 採扁平 CLI 原語與單層記憶體內 Nonce 歸屬隔離

為讓 lmux 內的 AI agent 能在不開啟全域 `allowCrossPaneSend`、亦不包裝各家 agent CLI 的前提下派出並管理同 **workspace** 的 **Worker tab**，我們決定沿用既有的扁平控制原語（擴充 `new-tab` / `send` / `wait` / `list`，新增 `read` / `close`），並在 `Pane` 上僅於記憶體記錄單層父子歸屬（`spawnedByPaneID`，不寫入 `layout.json`，單一 **父 tab** 上限 16 個，且僅綁定合法 `LMUX_PANE_NONCE`、絕不授予無 token 的分頁內行程）。**Worker tab** 本身採單層 containment，預設禁止存取共享 **Inspector 終端機**、呼叫 `new-workspace` 或遞迴 `new-tab`；當 **父 tab** 關閉或任一方跨 **workspace** 移動時，歸屬立即清除，回復為一般獨立 **終端機 tab**。

## Considered Options

- **開啟全域 `allowCrossPaneSend` 並依賴 prompt 約束**：會讓同一台機器上任何分頁內的 prompt-injected agent 取得全視窗任意分頁的讀寫權限，破壞 lmux 既有的 per-pane 隔離邊界。
- **新增封裝 agent CLI 的 `lmux worker spawn --agent ...` 高階子指令與註冊表**：違反 lmux「Never wrap agents」的核心原則，一旦上游 CLI 旗標變動或使用者需傳遞自訂旗標（如 `--model`、`--permission-mode`）即會受限，並與既有 `new-tab` / `wait` / `send` 形成雙套重疊協議。
- **將父子歸屬持久化至 `layout.json` 或支援多層遞迴 worker 樹**：重啟後殘留過期權限與孤兒 worker 難以清理，且遞迴結構（A → B → C）會衍生權限遞移與配額洩漏等複雜邊界，收益遠低於風險。

## Consequences

- `lmux new-tab` / `read` / `send` / `close` 維持與既有控制協議正交，AI agent worker 與一般 shell worker 共用同一套底層能力；agent 啟動旗標與可還原的 session 命名規範（如 Claude `--name`、Codex `codex resume`、**Antigravity** `-i` / `--resume`）由 `skills/lmux/SKILL.md` 引導而非寫死在 Swift 程式碼中。
- 同 UID 行程若主動 `setsid` 脫離 TTY 並清除環境變數仍屬非 OS sandbox 邊界（與既有 `Controller.swift` 一致），而日常分頁內的誤操作與 prompt-injection 橫向移動皆被單層歸屬與 containment 擋下。
