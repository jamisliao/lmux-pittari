# 支援 Antigravity (`agy` CLI) 生命週期 Hook、狀態機與對話恢復

## Why

1. **讓 **Antigravity** (`agy` CLI) 成為 lmux 的一等公民 Agent**：目前 lmux 僅對 Claude Code 與 Codex CLI 提供完整的 Hook 注入、側邊欄狀態追蹤、系統通知與重啟對話恢復；使用者在 lmux 執行 `agy` 時，無法從側邊欄與 **底部狀態列** 即時得知執行狀態、待輸入提問或失敗結果。
2. **相容 Antigravity 獨有的全域 Hook 結構與雙向 Stdout 協議**：與 Claude Code / Codex 共用 `{"hooks": ...}` 結構與單向靜默 Hook 不同，**Antigravity** 的 `~/.gemini/config/hooks.json` 採頂層命名群組（如 `"lmux"`）、區分扁平事件陣列與 `matcher` 工具事件陣列，且由 CLI、IDE 與 Antigravity 2.0 共用；因此必須在「不包裹 CLI、保留既有設定、非 lmux 環境零干擾輸出合法 JSON」的前提下完成整合。

## What Changes

1. **擴充統一 Hook 注入引擎（`Core/LmuxHooks`）**
   - 擴充 `HookInstaller.Target` 支援自訂頂層鍵（`rootKey`）與事件群組結構（`.standard` vs `.agyLifecycle`），並補齊 `HookInstaller` 內部對扁平與群組事件的安裝、移除、狀態檢查、diff 與 Pristine 逐字還原。
   - 新增 `AgyHookInstaller` 管理 `~/.gemini/config/hooks.json` 內的 `"lmux"` 群組，保留同檔案內既有自訂 Hooks（例如 `secret-and-env-guard`、`orca-status`）。
   - 為每個事件產生帶純 Shell JSON Fallback 的 Hook 指令，確保在 Antigravity IDE、Antigravity 2.0 或其他終端機執行時不啟動 Swift binary 也能秒退並輸出合法 JSON（`PreToolUse` 與 `Stop` 為 `{"decision":"allow"}`，其餘為 `{}`）。

2. **擴充 `lmux-hook` CLI 與事件正規化（`Core/lmux-hook`、`Core/LmuxHooks`）**
   - `lmux-hook` 支援 `lmux-hook agy <Event>`（所有結束路徑保證輸出合法 JSON）及 `--agy` 管理子命令（`install` / `uninstall` / `status`）。
   - `AgentKind` 新增 `.agy`（UI 顯示名稱 `"Antigravity"`）；`HookEvent` 新增 `.preInvocation` / `.postInvocation` 並支援 `camelCase` Payload 解析（`conversationId`、`toolCall.id/name/args`、`modelName`、`terminationReason`）、Antigravity PascalCase 工具參數擷取與 `snake_case` 工具分類。
   - `PaneAgent` 狀態機正確處理多輪 `PreInvocation`（不重複灌水 Turn 計數或清空 `lastTool`）、`ask_question` / `ask_permission` 轉為待輸入狀態，以及 `Stop` 依 `terminationReason` 分流為完成、失敗或使用者中斷。

3. **整合 App UI、設定、Onboarding 與重啟恢復（`App/Sources/LmuxUI`）**
   - 新增 `AgyHooksSetup` 與 `AgyCommand`（保留安全啟動旗標、過濾一次性與含密鑰旗標，重啟以 `agy --resume <conversationId>` 恢復）。
   - 選單列新增 `Install Antigravity Hooks…` / `Uninstall Antigravity Hooks…`，Settings → General 新增 Antigravity Hooks 管理區塊，啟動時依序檢查 Claude → Codex → Antigravity Onboarding 與過期路徑更新。
   - 全面將 `LmuxUI` 中二元的 `agent == .codex` / `!pane.runsCodex` 改為三方 exhaustive `switch agent`，避免 `.agy` 分頁被誤判為 Claude Code（標題、關閉提示、Rewind/Undo Send、Claude Transcript Parser、**右側 Inspector** 執行記錄）。

### Explicit Non-Goals
- 不解析 Antigravity `transcript.jsonl`（不含 History 搜尋索引、AI 標題萃取與 Copy Original Reply）。
- 不實作 Claude 專屬的對話倒回（Rewind）、Undo Send（`⌘Z`）與 Fork Session。
- Antigravity 無 `PermissionRequest` / `Notification` Hook，不涵蓋非工具層級的權限彈窗偵測。

## Impact

- **修改模組**：
  - `Core/Sources/LmuxHooks/`（`HookInstaller.swift`、`AgyHookInstaller.swift`、`HookEvent.swift`、`AgentState.swift`、`ToolCallStream.swift`）
  - `Core/Sources/lmux-hook/main.swift`
  - `Core/Tests/LmuxHooksTests/`（新增 `AgyInstallerTests`、`AgyPayloadTests`、`AgyStateTests`、`AgyCommandTests` 等測試）
  - `App/Sources/LmuxUI/`（`AgySetup.swift`、`AgyCommand.swift`、`HooksSetup.swift`、`Menu.swift`、`SettingsWindow.swift`、`Agent.swift`、`Persistence.swift`、`MessageActions.swift`、`Rewind.swift`、`Titles.swift`、`AgentTelemetryStore.swift`、`Model.swift`）
  - `beat/CONTEXT.md`
- **不變**：
  - `App/Sources/LmuxTerminal/` 與 `vendor/ghostty` 終端機繪圖路徑不變。
  - 既有 Claude Code 與 Codex CLI 的 Hook 格式、Pristine 備份與測試行為完全向後相容。
- **驗證方式**：
  - `swift test --package-path Core` 驗證所有 `LmuxHooks` 與 `lmux-hook` 單元與 CLI 契約測試。
  - `swift build --package-path App` 與 `App/scripts/apptest.sh --quick` 驗證 App 編譯與整合不回歸。
