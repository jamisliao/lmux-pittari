# 支援 Antigravity (`agy` CLI) — 技術設計

## Approach

本設計延續 lmux「不包裹 CLI、只透過 Hook 旁聽」的架構原則，透過**參數化擴充既有的 `HookInstaller.Target`**，將 Google Antigravity (`agy` CLI) 納入與 Claude Code、Codex CLI 一致的一等公民管線：

```mermaid
flowchart LR
  subgraph AGY["Antigravity CLI (agy)"]
    H["~/.gemini/config/hooks.json\n(\"lmux\" group)"]
  end

  subgraph Bridge["lmux-hook agy <Event>"]
    Fast["Outside lmux:\nShell fast-path -> JSON stdout"]
    Exec["Inside lmux:\nexec lmux-hook agy <Event>\n-> Unix Socket + JSON stdout"]
  end

  subgraph Core["Core / LmuxHooks"]
    EV["HookEvent\n(camelCase + normalization)"]
    SM["PaneAgent + ToolCallStream"]
  end

  subgraph App["App / LmuxUI"]
    Setup["AgyHooksSetup + AgyCommand"]
    UI["Menu / Settings / Sidebar / Inspector"]
  end

  H --> Fast
  H --> Exec
  Exec --> EV --> SM --> UI
  Setup --> H
  Setup --> UI
```

---

## Key Decisions

1. **擴充 `HookInstaller.Target`（`rootKey` + `GroupStyle`），而非重寫獨立 JSON 編輯器**
   - 既有 `JSONText` 引擎已具備位元組級定位與保留原檔縮排／換行能力。只需將 `HookInstaller` 內寫死的 `"hooks"` 根鍵與 `{"hooks": [...]}` 群組假設抽離為 `Target.rootKey`（`"lmux"`）與 `Target.style`（`.agyLifecycle`），即可讓 Claude、Codex、Antigravity 共用同一套 Diff、原子寫入與 Pristine 逐字還原機制。
2. **`PreToolUse` 與 `Stop` 回傳 `{"decision":"allow"}` 作為純旁聽放行，絕不使用 `"auto_approve"`**
   - 經查證官方最新 `https://antigravity.google/docs/hooks.md`，`PreToolUse` 與 `Stop` 皆將 `decision` 列為必填欄位：`PreToolUse` 的 `"allow"` 代表「交由下一個 Hook 或預設權限政策決定」，`Stop` 中只要 `decision != "continue"` 即允許結束迴圈（以 `"allow"` 滿足必填且語意清晰）。
   - 其餘事件（`SessionStart`、`PreInvocation`、`PostInvocation`、`PostToolUse`）一律輸出 `{}`。
3. **非 lmux 環境採純 Shell JSON Fallback，事件名稱以 CLI 參數傳遞並寫入 wire `"event"`**
   - `~/.gemini/config/hooks.json` 由 `agy` CLI、Antigravity IDE 與 Antigravity 2.0 共用，且 Hook 為同步阻塞執行。
   - 透過每事件專屬 Shell 指令（`[ -n "$LMUX_PANE_ID" ] && [ -x '<path>' ] && exec '<path>' agy <Event>; printf '<fallback>\n'; exit 0 # lmux-managed`）：
     - 在非 lmux 環境不啟動 Swift binary 即可零延遲輸出合法 JSON。
     - 在 lmux 環境以 `exec` 取代 `sh`，使 `lmux-hook` 的 `getppid()` 直接指向 `agy`（確保 `acceptHook` 與 `checkClaudeStillRunning` 精確運作，彌補 Antigravity 無 `SessionEnd` Hook 的限制）。
     - 事件名稱由 argv 傳入，使 `lmux-hook` 於所有結束路徑輸出對應 JSON，並透過 envelope 的 `"event"` 欄位送達 `HookEvent.parse(line:)`（官方 Antigravity stdin JSON 省略 `hookEventName` 時由 `"event"` 補全）。
4. **`HookEvent.Kind` 新增 `.preInvocation` / `.postInvocation`，不直接別名為 `UserPromptSubmit`**
   - Antigravity 的 `PreInvocation` 在單一回合的每次模型呼叫前皆會觸發（`invocationNum` 為 0-indexed）。僅在狀態從 `.idle` / `.done` 進入或 `invocationNum == 0` 時視為新回合，避免 tool loop 重複累加 `turnCount` 或清空 `lastTool`。
   - `Stop` 於事件解析階段依 `terminationReason`（不分大小寫）正規化：`"ERROR"` → `.stopFailure`、`"USER_CANCELED"` / `"USER_CANCELLED"` → `.interrupt`，其餘維持 `.stop`；當 `fullyIdle == false` 時代表背景工作尚未 settled，維持進行中且不提前結束工具紀錄或送出完成通知；`PostToolUse` 含非空 `error` 時正規化為 `.postToolUseFailure`，並優先以 `toolUseID` / `stepIdx` 關聯並行的工具紀錄。
5. **全面將 `LmuxUI` 二元判斷重構為 Exhaustive `switch agent`**
   - 消除 `HooksSetup`（8 處）、`Persistence`、`Agent`、`MessageActions`、`Rewind`、`Titles`、`AgentTelemetryStore` 中 `agent == .codex ? ... : ...` 與 `!pane.runsCodex` 寫法，改由編譯器強制檢查三種 `AgentKind`，並阻斷 `.agy` 分頁將 Antigravity `transcript.jsonl` 誤送進 Claude `TranscriptIndex`。

---

## Components

### 1. `Core/Sources/LmuxHooks/HookInstaller.swift` & `AgyHookInstaller.swift`
- `HookInstaller.Target` 新增 `rootKey: String = "hooks"` 與 `style: GroupStyle = .standard`（`.standard` / `.agyLifecycle`）。
- 補齊 `HookInstaller` 內部 6 處 flat vs grouped 與 `rootKey` 參數化：`desired(for:hookPath:target:)`、`command(hookPath:argument:event:style:)`、`containsLmux(_:flat:)`、`strip(_:_:flat:)`、`status(of:target:)`、`document(_:events:target:)`、`Kept.init(original:target:)`、`planUninstall`、`InstallError.description`。
- 新增 `AgyHookInstaller.swift`（對稱 `CodexHookInstaller.swift`）：定義 6 個生命週期事件、`defaultHooksPath()`（`~/.gemini/config/hooks.json`）、`isInstalled()`、`planInstall`、`planUninstall`、`status`、`isComplete`。

### 2. `Core/Sources/lmux-hook/main.swift`
- `runHookMode(agent: .agy, event: args[1])`：無論任何 early-exit 或正常路徑皆透過 `emitAgyResponse(event:)` 輸出合法 JSON 並 exit 0。
- 管理子命令改為三方 target 選擇（預設 Claude / `--codex` / `--agy`，互斥檢查 `--codex --agy`）。

### 3. `Core/Sources/LmuxHooks/HookEvent.swift`, `AgentState.swift`, `ToolCallStream.swift`
- `AgentKind` 新增 `.agy`（`displayName == "Antigravity"`）。
- `HookEvent` 新增 `.preInvocation` / `.postInvocation`、`invocationNum: Int?`、雙格式欄位 fallback（`hookEventName`、`conversationId`、`transcriptPath`、`modelName`、`toolCall.{id,name,args}`、`terminationReason`、過濾空字串 `error`），以及事件正規化。
- `HookEvent.argument(...)` 補齊 Antigravity PascalCase 參數鍵（`CommandLine`、`AbsolutePath`、`TargetFile`、`Path`、`DirectoryPath`、`SearchDirectory`、`SearchPath`、`Query`、`Pattern`、`Url`）。
- `ToolCategory.from(name:)` 與 `Agent.swift:readOnlyTools` 補齊 Antigravity `snake_case` 工具名稱（`run_command`、`read_file`、`view_file`、`edit_file`、`write_file`、`write_to_file`、`replace_file_content`、`multi_replace_file_content`、`list_dir`、`find_by_name`、`grep_search`、`search_web`、`read_url_content`、`list_permissions`）。
- `PaneAgent.handle` 實作 `.preInvocation` 新回合判定與 `ask_question` → `.needsInput(.question)`、`ask_permission` → `.needsInput(.permission)`，並於 `PostToolUse` / 後續工具呼叫清除待輸入狀態。

### 4. `App/Sources/LmuxUI/AgySetup.swift` & `AgyCommand.swift`
- `AgyHooksSetup`：`agyHooksOnboardingDone` / `agyHooksUpdateOfferedFor`、逐事件 `installedHookIsStale`、`offerAgyHooksIfNeeded()`（串接於 Claude → Codex 之後）、`captureAgyResumeCommand`。
- `AgyCommand`：產生 `agy <safe flags> --resume <id>`；保留 `--model`、`--mode`、`--effort`、`--agent`、`--add-dir`、`--project`、`--sandbox`、`--dangerously-skip-permissions`、`--settings`（僅檔案路徑，過濾內聯 JSON）；剔除 `-p`/`--print`/`--prompt`（帶值）、`--print-timeout`（帶值）、`--disable-slash-commands`、`-i`/`--prompt-interactive`（帶值）、`-c`/`--continue`、`-r`/`--resume`/`--conversation`（帶值）、`--new-project`、`--output-format`、`--input-format`、`--json-schema`、`--log-file`、`--remote-control`、`--remote-agent`（開關）。

### 5. `App/Sources/LmuxUI/` 既有檔案整合
- `Agent.swift`：依賴 `exec` 使 `getppid()` 直接指向 `agy`，並嚴格拒絕 `ancestorGroups` 包含前台 PGID 的巢狀子程序（`isNestedClaude` / `acceptHook`）；`captureResumeCommand` 支援 `.agy`；`describe(.question)` 與 `body(_:agent:)` 依 `agent.displayName` 輸出；`interruptKeyPressed` 僅限 `.claude`；阻斷 `.agy` 進入 Claude `TranscriptCache`。
- `HooksSetup.swift`、`Persistence.swift`、`Menu.swift`、`SettingsWindow.swift`、`MessageActions.swift`、`Rewind.swift`、`Titles.swift`、`AgentTelemetryStore.swift`、`Model.swift`：全面重構二元判斷為三方 `switch agent`，新增選單項目與 Settings → General 區塊。

---

## Verification Plan
- `Core/Tests/LmuxHooksTests/` 新增 `AgyInstallerTests.swift`、`AgyPayloadTests.swift`、`AgyStateTests.swift`、`AgyCommandTests.swift` 及 `lmux-hook agy` stdout 契約測試。
- 執行 `swift test --package-path Core`、`swift build --package-path App` 與 `App/scripts/apptest.sh --quick`。
