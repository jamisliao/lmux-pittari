# 設計：Worker Tab（受管子分頁與單層父子歸屬）

## Approach

### 整體架構

本變更在不包裝任何 AI agent CLI、不放寬預設全域 `allowCrossPaneSend` 的前提下，於既有 `ControlServer` + `lmux-cli` 架構上補齊一組正交原語，讓 **父 tab** 能在同一個 **workspace** 背景派出並管理 **Worker tab**，同時涵蓋 AI agent（Claude Code、Codex、**Antigravity**）與一般 shell 背景工作：

```
父 tab (LMUX_PANE_NONCE)
  ├─ lmux new-tab --background --cwd DIR --title TITLE --cmd CMD --json
  ├─ lmux wait <worker> --timeout 1800 --json        (AI agent 狀態與回覆)
  ├─ lmux read --pane <worker> [--lines|--viewport|--all] [--json]
  ├─ lmux send --pane <worker> [--] TEXT
  └─ lmux close <worker> [--force] [--json]
          │
          ▼  AF_UNIX (0o600, peerIsSameUser)
  ControlServer ──► resolveCaller(req) [fail-closed]
          │
          ▼
  LmuxController
    ├── Pane.spawnedByPaneID: String?   (記憶體內單層歸屬，上限 16)
    ├── Tabs.swift / SidebarTabs.swift  (背景不搶焦點 + 輕量 worker 圖示)
    └── WorkerControl / InspectorControl (共用 bounded tailLines/tailUTF8 + 密碼保護)
```

---

## Key Decisions

### 1. 扁平原語＋單層記憶體內 `LMUX_PANE_NONCE` 歸屬權限與 Worker Containment（See `docs/adr/0007-single-level-worker-tab-ownership.md`）
- **決定**：沿用既有扁平 CLI 指令族（擴充 `new-tab`、`send`、`wait`、`list`，新增 `read`、`close`），不在 `lmux` 內新增封裝 agent CLI 啟動旗標的 `lmux worker` 層；於 `Pane` 增加不持久化至 `layout.json` 的 `spawnedByPaneID: String?`，並導入統一呼叫者解析 `resolveCaller(req)`：
  - `.invalidToken`：收到非空但無效的 `token` 一律 fail-closed 拒絕（永不降級成 `.external`）。例外是 `notify`：它不讀取也不輸入任何分頁，而行程可能活得比分頁或 lmux 久，所以不驗證 token。
  - `.pane(Pane)`：唯一可建立與行使 `spawnedByPaneID` 所有權的身份（須同 **workspace** 且 `caller.spawnedByPaneID == nil`；單一 **父 tab** 存活上限 16 個，不因 `allowCrossPaneSend` 繞過）。
  - `.tokenlessPane(Pane)`：僅供防繞過辨識（防止分頁內行程清除環境變數後偽裝外部呼叫）；永遠不可建立或行使 worker ownership（`new-tab` / `read` 限 self、`send` 維持既有契約、`close` 一律拒絕），且仍套用 worker containment。讀自己也需 `allowExternalSend`。
  - `.inspector`：不可操控中央分頁（`send` / `ask-create` 拒絕時保留既有 `.crossPaneDenied` / `allowCrossPaneSend` 錯誤契約；`inspector-*` 保留 `inspectorSelfCallerError`）。`new-tab` 比照 `.external`：不帶 `--cmd` 放行，帶 `--cmd` 需 `allowExternalSend`，都不建立歸屬。
  - `.external`：受 `allowExternalSend` 控管（僅外部不帶 `--cmd` 的純 `new-tab` 維持既有相容放行；`read` 必須明確帶 `--pane` 且需 `allowExternalSend`）。
  - `allowCrossPaneSend` 開啟時，`send` 與 `read` 都可及於所有分頁；`close` 不受它影響。
- **Worker Containment（深度 1）**：當 `caller`（含 `.pane` 與 `.tokenlessPane`）本身為 **Worker tab**（`spawnedByPaneID != nil`）且 `!allowCrossPaneSend` 時，拒絕存取共享 `inspector-*`、拒絕所有 `new-workspace`（含不帶 `--cmd`）、拒絕遞迴 `new-tab`。
- **生命週期清理**：在 `discard(parent)` 與任一方跨 **workspace** 移動（`moveTab(_:into:at:)`、`moveTab(_:splitting:_:)`、`moveTabToNewWorkspace(_:)`）時，經共用 helper `clearWorkerOwnershipIfWorkspaceChanged` 立即清空受影響的 `spawnedByPaneID = nil`（含 parent 移走時清空其所有 children），並對受影響 **workspace** 呼叫 `refreshTabStrips(ws)`；同 **workspace** 內拖成獨立 split 保留歸屬。
- **誠實註記非 OS sandbox 邊界**：同 UID 行程主動 `setsid` 脫離 TTY 並清除環境變數會退化成 `.external`（沿用既有 `Controller.swift` 記錄的防誤操作邊界）；`lmux wait` 維持既有相容性不驗證 token。
- **已知限制：Codex 共用背景 server 會認錯呼叫者**：Codex 預設讓多個 session 共用一個 app-server，session 執行的指令沿用啟動 server 的那個分頁的環境變數。`resolveCaller` 有 token 就只認 token，因此其他 Codex 分頁執行的 `lmux` 會被當成啟動 server 的分頁，歸屬與 containment 也以那個分頁判斷（Codex 0.177.4 實測，`lmux read --json` 回傳啟動者的 `pane`）。目前的避法是以 `--disable daemon_auto_start` 啟動 Codex，寫在 `skills/lmux/SKILL.md`；它不是強制的，程式面的修正另開 change。

### 2. 授權順序防探測與一致的密碼輸入保護
- **決定**：`new-tab`、`read`、`send`、`close` 一律先驗證 `.invalidToken` 與無條件未授權呼叫者，再查 `pane(id:)`，再查 `surface != nil`，避免對未授權呼叫者洩漏分頁 ID 是否存在或是否為 **預覽 tab**。
- `send` 與 `read` 一致檢查 `!(surface.asksForPassword || secureKeyboardEntry)`（對 self 與 **Worker tab** 一視同仁）；`asksForPassword` 直接查 tty（canonical 且不回顯），因為沒有焦點的 tab 上 `passwordInput` 是舊值；`send` 另檢查 `!(pane.busy || surface.inputHeld)` 修補 `undoSend` 非同步空窗，`read` 比照 `inspector-read` 不擋 `inputHeld`。
- `ask-wait` / `ask-ack` 維持將 `.invalidToken` 映射為統一的未授權錯誤訊息，不破壞既有安全回歸測試。

### 3. `lmux close` 分層守衛（Hard Invariants vs Soft Guards＋`.done` 正向豁免）
- **決定**：`lmux close (<id> | --pane ID) [--force] [--json]` 永不預設 `$LMUX_PANE_ID`，並將關閉防呆切為兩層：
  - **Hard Invariants（即使 `--force` 亦不可繞過，錯誤訊息不提示 `--force`）**：不可關閉自己（`target === caller`）、不可關閉 **釘選的 tab**（`pinned`）、不可關閉 **預覽 tab**（`surface == nil`）、不可關閉 `busy || inputHeld` 分頁、不可關閉 **workspace** 最後一個分頁（`ws.panes.count <= 1`）。
  - **Soft Guards（預設拒絕並提示 `--force`；加 `--force` 可覆寫）**：
    1. 目標目前顯示於分割格前景（`leaf.shownTab === target`；刻意不限 `ws === model.selected`，保護使用者切去他處後原本正檢視的分頁）。
    2. Agent 處於 `.running`、`.needsInput`（含待確認 `ask`）或 `.failed`（失敗時預設保留分頁供使用者排錯，與 Skill SOP 一致）。
    3. 前景有活程序（`runningProcess(target) != nil || target.surface?.needsConfirmQuit == true`）時預設拒絕，**唯一正向豁免條件**為：`target.display` 明確為 **完成**（`.done`，**不含 `.idle` 與 `.failed`**）**且**目前前景行程組確實仍是該已知互動式 agent（`runsClaude` 驗證 `claudePID` 的 `pgid == foregroundPID` / `codexReport` 驗證前景為 Codex / native OSC reporter 驗證 `programGroup == foregroundPID`）。此正向驗證避免 `SessionStart` / `userTyped()` 的 `.idle` 競態與 `Ctrl-Z` 暫停後誤殺非 agent 前景程式。
- **關閉前擷取最終 Snapshot**：在呼叫 `closePane` 前擷取 `{closed: true, pane, workspace, title, agent, session, state}`，確保父 agent 在單次收尾拿到最終可還原資訊。

### 4. 背景開關分頁就地更新 `TabStripView`（零 `rebuildContent()`、零搶焦點）
- **決定**：
  - `newTab` 新增顯式 `cwd: String? = nil`、`title: String? = nil` 參數；CLI 呼叫端傳入 `after: target`（`cwd` 優先序 `cwd ?? (splitInherits ? (after ?? pane).cwd : nil) ?? workingDirectory()`），傳入 `startHidden: !select || ws !== model.selected`，有 `command != nil` 時同步設 `tab.lastSentAt = Date()`（防止緊接的 `lmux wait` 秒回 **閒置**）。
  - `--title` 清理順序為「**先**將 `\n`/`\r`/`\t` 折疊成空白，**再**移除其餘 C0/C1/DEL 控制字元，trim 並截斷至 128 字元，驗證 `!Pane.displayTitle(s).isEmpty` 後於 `insert(...)` **之前**呼叫 `titleState.setManualTitle(s)`」。
  - 當 `insert(..., select: false)` 或 `closeTab` 關閉非顯示分頁且 `ws === model.selected` 時，**不呼叫 `rebuildContent()` 亦不呼叫 `focusCurrent()`**（因 `rebuildContent()` 移除 `treeSlot` 子視圖會迫使 `FindBar.field` 與目前 `SurfaceView` resign `firstResponder`），改就地更新 `leaf.shownTab?.existingView?.tabStrip = leaf.hasStrip ? leaf.strip : nil` + `refreshHeaders(ws)` + `root.updateHeader()`。
  - 當 `--force` 關閉已被拖成獨立 split 的 **Worker tab** 時，`focusRestorer(closing:)` 一併保存非目標分頁的存活 `firstResponder`（**Inspector 終端機**、**待確認面板**、**底部玻璃膠囊**、存活中的 `FindBar.field`）。例外：被關閉的正是 `focusedPane` 時，焦點交給接手的分頁，只有 **Inspector 終端機** 保有焦點。

### 5. Swift 層 Bounded `read`（不更動預編譯 `GhosttyKit.xcframework`）
- **決定**：共用 `InspectorControl` 的讀取上限（預設 100 行、最大 10,000 行、1 MiB UTF-8 `tailUTF8`），並針對背景 occluded `SurfaceView`（`scrollbar == nil`）做三項補強：
  1. `--all` 模式同樣套用 `tailLines(..., count: 10_000)`；
  2. `viewportRows` 改讀 live C API `Int(surface.surfaceSize?.rows ?? 0)`；
  3. `tailLines` 改由尾端往回掃描 UTF-8 `\n`（`O(輸出行數)`），並拒絕未知 `mode` 與 `NSNumber` 的 `CFBoolean` bridge。
- 不在本變更修改 `vendor/ghostty` 或重編 `GhosttyKit.xcframework`；若日後需要進一步減少 occluded 10 MB scrollback 拷貝，可另立小變更補 `ghostty_surface_scrollbar` C API。

### 6. UI 輕量標示與 JSON 向後相容
- **UI**：`Pane.spawnedByPaneID` 為 `@Observable` 屬性。`SidebarTabItem` 新增 `isWorker: Bool = false`（14pt 圖示位：`doc.text` / `arrow.turn.down.right` / `terminal`）；`TabStripView.Item` 新增 `worker: Bool`，保留左側 5×5 狀態燈，於狀態燈與標題間加 9pt 淡色 `arrow.turn.down.right`（`textTertiary`）並將佔寬納入 `TabStripView.update()` 的 `full` 計算。
- **JSON**：`spawnedBy` 僅在非 `nil` 時輸出於 `list --json`、`wait --json`、`new-tab --json`（維持 `Agents.swift:601` 既有精確 key set 測試相容）；`wait --json` 另附 `title`。`ControlServer.respond`、`answerWait` 與 CLI `printJSON` 統一加上 `.withoutEscapingSlashes`；CLI `readResponse` 採 64 KiB buffer 並正確處理 `EINTR` / `ready < 0`。

---

## Components

| 元件 / 檔案 | 職責與改動重點 |
|---|---|
| `App/Sources/LmuxUI/Model.swift` | `Pane` 新增 `@Observable` 的 `spawnedByPaneID: String?`（不進 `layout.json`）。 |
| `App/Sources/LmuxUI/WorkerControl.swift`（新增） | 集中 `resolveCaller(req)`、worker containment、16 配額上限與標題清理。 |
| `App/Sources/LmuxUI/WorkerRead.swift`（新增） | `handlePaneRead`、`tailLines`（從尾端掃描）與 `tailUTF8`。 |
| `App/Sources/LmuxUI/WorkerClose.swift`（新增） | `handlePaneClose`（Hard/Soft 守衛＋正向互動 agent 驗證＋關閉前 snapshot）。 |
| `App/Sources/LmuxUI/ControlServer.swift` | 路由 `read`、`close`；更新 `new-tab`、`send`、`list`、`notify` 走 `resolveCaller` 與條件式 `spawnedBy`；`respond` / `answerWait` 加 `.withoutEscapingSlashes`。 |
| `App/Sources/LmuxUI/Controller.swift` | 更新 `SendResult`（補 `.invalidToken`、`.secureInput`）、`send` 檢查密碼輸入與 `pane.busy \|\| surface.inputHeld`；`discard(pane)` 清空子 pane 歸屬並刷新 tab strip；`focusRestorer(closing:)` 保存存活的非目標 responder。 |
| `App/Sources/LmuxUI/InspectorControl.swift` | 接入 `resolveCaller`（保留既有測試錯誤契約）、對 worker 套用 containment、共用 `tailLines` / `tailUTF8` 與 live `surfaceSize?.rows`。 |
| `App/Sources/LmuxUI/AskControl.swift` | 接入 `resolveCaller`（保留 `ask-create` / `ask-wait` / `ask-ack` 既有錯誤與防存在性洩漏契約）。 |
| `App/Sources/LmuxUI/Tabs.swift` | `newTab` 支援 `cwd`、`title`、`after: target`、`startHidden: !select \|\| ws !== model.selected`、`lastSentAt`；背景 `insert` / 關閉非顯示 tab 就地更新 `tabStrip` 不呼叫 `rebuildContent()`；三個 `moveTab*` 路徑呼叫跨 workspace 歸屬清理並刷新 tab strip；`TabStripView.Item` 與 `update()` / `draw()` 加入 `worker` 輕量圖示與寬度。 |
| `App/Sources/LmuxUI/SidebarTabs.swift` | `SidebarTabItem` 新增 `isWorker: Bool = false`，`SidebarTabChildRow` 依 `isPreview` / `isWorker` 切換圖示。 |
| `App/Sources/LmuxUI/Wait.swift` | `waitAnswer` 補上 `"title"` 與條件式 `"spawnedBy"`。 |
| `App/Sources/lmux-cli/main.swift` | 擴充 `new-tab`（`--cwd`、`--title`、`--json`，修 `rest.contains("--background")` 與 `~` 展開）、新增 `read` 與 `close`（支援 positional 或 `--pane`、拒未知 `-` 旗標與空值）、強化 `send`（`--` / flag-stop、過濾空 `LMUX_PANE_ID`）、`printJSON` 加 `.withoutEscapingSlashes`、`readResponse` 64 KiB + `EINTR`、純文字輸出過濾控制字元。 |
| `skills/lmux/SKILL.md`、`docs/src/cli.md`、`docs/agents.md`、`GLOSSARY.md` | 補齊 Worker Tab 協作 SOP：預設 `lmux wait`（不加 `--until done` 才能即時接到 `needs input`）、三大 agent 互動啟動與 resume 語法（`claude --name` / `claude --resume`、`codex` / `codex resume` + 間隔 `sleep 2`、`agy -i` / `agy --resume` 且註明未進 `⇧⌘H`）、長 prompt 寫暫存檔防 shell quoting 卡死、確認結果與 session 後關閉並於總結附上 resume 指令。 |

---

## Testing Strategy

- **新增 headless 測試套件**：`App/Sources/lmux-apptest/WorkerTabs.swift`，註冊於 `App/Sources/lmux-apptest/main.swift`（`--worker-tabs`）與 `App/scripts/apptest.sh`（獨立 `run_worker_tabs_suite`，使用隔離 zsh + `GHOSTTY_RESOURCES_DIR`，不設 `LMUX_PANE_COMMAND=sink.sh`；測試內明確設 `c.allowExternalSendAtLaunch = false` 避免被環境變數掩蓋）。
- **核心覆蓋面**：
  1. 權限與安全：`.invalidToken` fail-closed、`.tokenlessPane` 無 ownership 且不可 `close`、單層 worker containment（`inspector-*`、全 `new-workspace`、遞迴 `new-tab`）、16 上限與 `discard`/跨 workspace 移動釋放、授權順序防探測、`asksForPassword` 封鎖 `read`/`send`。
  2. 生命週期與焦點：`new-tab --background --cwd --title --cmd --json`（含 `lastSentAt` 防 `wait` 秒回 `idle`、背景開關不搶 `FindBar` / `Inspector Terminal` / `SurfaceView` 焦點）、occluded 背景 `lmux read`（含 10,000 行 / 1 MiB 上限、非法參數防禦）、`lmux close` Hard/Soft 分層守衛（用 temp `fakebin/claude` + `sendHook` 決定性驗證 `.done` 互動 agent 免 `--force` 關閉、`.idle` 競態與 `.failed` 受 Soft Guard 保護）。
  3. UI 與零回歸：驗證 `SidebarTabItem.isWorker`（含 `SidebarTabs.swift` 像素斷言）與 `TabStripView.Item.worker` 狀態同步，並重跑 `--liquid-glass-workbench`、`--status-extras`、`--preview`、`--sidebar`、`--inspector-terminal`、`--inspector-ask` 與完整 `App/scripts/apptest.sh`（含 `Security`、`Agents`、`PaneTabs`）。
