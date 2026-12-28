# Proposal: worker-tab

## Why

目前在 lmux 中央 **終端機 tab** 進行對話的 AI agent（Claude Code、Codex、**Antigravity**）在拆解任務後，若想自動派出獨立子工作，既有工具存在明顯缺口：
- `lmux new-workspace` 會將工作散落到不同 **workspace**，不利於在同一工作區集中切換與監看；
- `lmux new-tab` 雖能在同一 **workspace** 開新 **終端機 tab**，卻缺乏父子歸屬模型，**父 tab** 預設無法對自己開出的子 tab 執行 `send`、無法讀取終端畫面（沒有 `lmux read`）、無法於收尾後安全關閉（沒有 `lmux close`），且無法在開 tab 時指定 `--cwd` 或 `--title`；
- 既有 `newTab` 在背景開 tab 時既未傳入 `after: target` 與 `startHidden`（容易抓錯其他分頁的目錄並觸發 `rebuildContent()` 搶走鍵盤焦點），又漏設 `lastSentAt`（導致 `new-tab --cmd` 後緊接 `lmux wait` 可能誤判為已就緒）；
- 若不自動關閉已完成的 **Worker tab**，**Pane Tab Strip** 會迅速堆積大量過期分頁；但若缺乏清楚的 session 命名與關閉前 metadata 回傳機制，使用者關掉後便難以透過 session 名稱或 ID 還原對話。

## What Changes

1. **統一呼叫者識別與單層父子歸屬模型**：
   - 在控制伺服器導入統一且 fail-closed 的呼叫者識別（區分無效 token、合法 **終端機 tab**、**Inspector 終端機**、無 token 的 tab 內行程與外部呼叫），保留既有 `lmux ask`、`lmux inspector` 與 `lmux send` 的測試與錯誤契約。
   - 在記憶體層級於 `Pane` 記錄單層父子歸屬（`spawnedByPaneID`），單一 **父 tab** 同時最多擁有 16 個存活的 **Worker tab**；**父 tab** 關閉或任一方跨 **workspace** 移動時立即清空歸屬。
   - **Worker tab** 本身採單層隔離（containment）：預設禁止存取共享 **Inspector 終端機**、禁止呼叫 `lmux new-workspace`、禁止遞迴派出子 **Worker tab**。
2. **擴充並補齊受管 Worker Tab 的最小共用 CLI 原語**：
   - `lmux new-tab`：新增 `--cwd DIR`、`--title TITLE`、`--json`；修正背景開 tab 繼承目標 tab 工作目錄、設定 `lastSentAt`、啟用 `startHidden`，且背景開／關分頁不呼叫 `rebuildContent()` 也不搶走使用者焦點（含 FindBar、**Inspector 終端機**、**待確認面板**）。
   - `lmux read`（新增）：比照 `lmux inspector read` 提供 `--lines` / `--viewport` / `--all` / `--json`（上限 10,000 行與 1 MiB UTF-8），允許讀自己或自己派出的 **Worker tab**，並強制密碼輸入（secure input）保護。
   - `lmux send`：放行 **父 tab** 對自己派出的 **Worker tab** 送出輸入與控制鍵，補上 `--` / flag-stop 解析、密碼輸入保護與 `busy || inputHeld` 守衛。
   - `lmux close`（新增）：支援 `lmux close <id>` 或 `--pane ID`（永不預設目前 tab），採「Hard Invariants（`--force` 不可繞過）＋ Soft Guards（`--force` 可覆寫）」分層防護；允許已完成（`.done`）且前景仍為該已知互動式 agent 的 **Worker tab** 免 `--force` 正常關閉，並於關閉前擷取並回傳最終 `{closed, pane, workspace, title, agent, session, state}`。
   - `lmux wait --json` 與 `lmux list --json`：僅於 **Worker tab** 時附帶 `spawnedBy`（維持既有精確 key 比對相容），`wait --json` 另附 `title`。
3. **輕量 UI 標示與 Skill / 文件協作 SOP**：
   - 在 **Tab 子列** 與 **Pane Tab Strip** 為 **Worker tab** 顯示輕量圖示（`arrow.turn.down.right`），不新增多層樹或額外噪音；歸屬清除時立即回復一般 **終端機 tab** 外觀。
   - 更新 `skills/lmux/SKILL.md`、`docs/src/cli.md`、`docs/agents.md` 與 `GLOSSARY.md`，建立完整的 **Worker tab** 協作 SOP（涵蓋 Claude Code `--name`、Codex `codex resume`、**Antigravity** `-i` / `--resume` 差異、長 prompt 寫檔避開 shell quoting 陷阱、確認結果與 session 資訊後收尾並於總結附上可 resume 指令）。

## Impact

- **受影響元件**：`LmuxUI`（`Model`、`Tabs`、`SidebarTabs`、`Controller`、`ControlServer`、`InspectorControl`、`Wait`、`Titles`）、`lmux-cli`（`main.swift`）、`skills/lmux/SKILL.md`、`docs/src/cli.md`、`docs/agents.md`、`GLOSSARY.md`、`lmux-apptest`（新增 `WorkerTabs.swift` 並更新 `main.swift`、`App/scripts/apptest.sh`、`SidebarTabs.swift`）。
- **既有行為相容性**：不包裝任何 agent CLI；無 `--json` 的 `lmux new-tab` 與 `lmux list` 維持原有輸出格式；手動 `⌘T` / `+` 開出的分頁與既有外部不帶 `--cmd` 的 `new-tab` 維持既有行為；既有 `Security`、`Agents`、`PaneTabs`、`SidebarTabs`、`InspectorTerminalControlTests`、`InspectorAskTests`、`PreviewInteractions`、`LiquidGlassWorkbenchTests` 全數維持相容。
- **安全性**：維持預設禁止全域跨 pane 送字（`allowCrossPaneSend = false`），僅開放綁定 `LMUX_PANE_NONCE` 的單向單層「父 → 子」控制權，並以 fail-closed token 驗證、密碼輸入封鎖、防探測授權順序與分層關閉守衛保護使用者分頁。
