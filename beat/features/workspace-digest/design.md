# Design: ask-context-ai-digest

## Approach

在現有的 `SessionIndex`（`sessions.db`）與 `HistoryModel` 之上加入一條低干擾的本機背景摘要管線，並同時供應給 **右側 Inspector** 新增的「脈絡摘要」分頁（取代原「變更 (Diff)」分頁）與 **待確認面板**：

```
Claude / Codex JSONL
        │ (既有增量索引 via HistoryModel / HistoryIndexer)
        ▼
HistoryModel.queue ──▶ SessionIndex (sessions.db: sessions + turns_fts)
        │ (瞬間讀取 pending 批次；不於推論期間佔用 queue)
        ▼
WorkspaceDigestCoordinator (actor) ──▶ LocalDigestModel (protocol)
        │                                 ├─ macOS 26+: FoundationModels (純文字, maxTokens=150, timeout=12s)
        │                                 └─ macOS <26 / 測試: Unavailable / Mock
        ▼ (瞬間寫回 HistoryModel.queue)
sessions.db (session_digest_chunks + workspace_digest_cache)
        │ (非同步 SQLite 快取讀取，canonical cwd + ts >= now - 3h)
        ├─────────────────────────────────────────────┐
        ▼                                             ▼
AppModel.workspaceDigest                       AskContextBuilder ──▶ AskContextCardView (待確認面板)
  └─ InspectorDigestView (右側 Inspector「脈絡摘要」) └─ Session 上下文補充頂部總結 + 可展開時間軸
```

核心原則：
1. **讀寫完全分離且不阻塞 `HistoryModel.queue`**：`HistoryModel` 管理 App 內的 `SessionIndex` 連線；`WorkspaceDigestCoordinator` 只在讀取未整理批次與寫回摘要的毫秒級瞬間進入 `HistoryModel.queue`，長達 12 秒的模型推論全程在 `queue` 外執行；UI 切換分頁或開啟 **待確認面板** 只讀快取，絕不現場推論。
2. **兩階段純文字整理（方案 C）**：先將每 4 輪新增對話壓縮成 1 則帶時間戳的 **對話脈絡小塊**，再以同 canonical `cwd` 最近 3 小時的小塊彙整出 2 句 **工作區脈絡總結**。
3. **雙入口一致性與安全降級**。兩處共用同一份 `sessions.db` 快取。推論逾時時跳過未完成的寫入，保留仍有效的快取並等待背景重試。Inspector 顯示有效小塊或總結，沒有有效內容時顯示對應狀態。待確認面板在模型可用且已有有效總結時顯示總結與時間軸，其餘情況沿用原本的 **Session 上下文補充**。

## Key Decisions

### 1. 純文字輸出取代 `@Generable` 結構化 JSON
- **背景**：實測 macOS 27 `FoundationModels`（3B 本機模型）在 8 次 `@Generable` 呼叫中出現 1 次提早閉合 `}` 並洩漏亂碼；二次壓縮總結時亦因 JSON 約束崩壞。改用純文字輸出後 3/3 乾淨穩定（1.3–2.0s）。
- **決定**：小塊與總結皆使用純文字 `session.respond(to:options:)`，搭配固定 `GenerationOptions(maximumResponseTokens: 150)`、單次 12 秒 timeout，以及輸出清洗（移除多餘引號／控制字元、過短或含異常片段直接捨棄）。
- **代價**：需靠簡單規則把總結切成 1–2 句，無法用型別系統強約束多欄位；但對於單純文字摘要完全足夠且穩定度大幅提升。

### 2. 以 canonical `cwd` + 時間窗（3 小時）為單位查詢，而非綁定單一 `session_id`
- **ADR**：See `docs/adr/0006-workspace-scoped-local-digest.md`.
- **背景**：開發者常在同一 **workspace** 內頻繁使用 `/clear` 開啟新 session；若只綁單一 `session_id`，`/clear` 後會立刻失去前幾小時背景。此外 macOS 常見 `/tmp` vs `/private/tmp`、symlink 或尾端 `/` 差異。
- **決定**：
  - 所有寫入與查詢的 `cwd` 統一經 `canonicalDigestCwd(_:)` 正規化（`URL(fileURLWithPath:).standardizedFileURL.resolvingSymlinksInPath().path`，並移除非根目錄的尾端 `/`）。
  - `session_digest_chunks` 同時存 `session_id`、`cwd`、`start_turn`、`end_turn`、`start_ts`、`end_ts`；查詢與彙整 **工作區脈絡總結** 以 canonical `cwd` 且 `end_ts >= now - 10800` 為條件（跨 `/clear` 串接、跨 workspace 嚴格隔離）。
  - 僅對 `sessions.hidden = 0` 的可見對話進行整理（自動排除軟刪除對話與 Codex subagent/review thread）。
  - 執行 `purgeCopies(_:)`、`moveToTrash(_:)` 或 `setHidden(id, true)` 時，於同一 SQLite transaction（且在 `purgeCopies` 的 `PRAGMA wal_checkpoint(TRUNCATE)` 之前）級聯刪除該 `session_id` 的小塊並清除受影響 `cwd` 的 `workspace_digest_cache`。

### 3. 增量觸發門檻與單一背景佇列
- **背景**：`FoundationModels` 共享系統 ANE/GPU 佇列；同時並發或過頻繁觸發會影響效能預算與電量。
- **決定**：使用單一串行 `actor` (`WorkspaceDigestCoordinator`)，每次只處理 1 個待整理批次：
  - 累積滿 4 個未整理回合即觸發 1 次小塊整理；若未滿 4 輪但 session 已閒置超過 60 秒且至少有 2 個未整理回合，也補整理 1 次尾段。
  - 每輪輸入截斷（prompt 前 120／後 60 字、reply 前 180／後 120 字），確保 4 輪輸入落在 ~1,200–1,800 字，遠低於 4096 token 上限。
  - `turns_fts.ts` 若為 `NULL`，依序 fallback 至該 session 的 `sessions.updated`、再 fallback 至寫入當下時間，確保 `start_ts`/`end_ts` 滿足 `NOT NULL`。
  - `lmux-apptest` 與效能基準測試一律注入 `UnavailableDigestModel` 或測試用 mock，不喚醒系統模型。

### 4. 移除右側 Inspector「變更 (Diff)」分頁，原地替換為「脈絡摘要」分頁
- **背景**：使用者希望不限於 `lmux ask` 觸發時，平時就能在 **右側 Inspector** 直接瀏覽本機整理的近期工作脈絡，並精簡較少使用的「變更 (Diff)」分頁。
- **決定**：
  - `InspectorTab` 移除 `.diff`、新增 `.digest`，`RightInspectorView.visibleTabs` 順序調整為 `[.preview, .documents, .digest, .trace, .terminal]`（有進行中 **問答工作階段** 時最前加 `.ask`）。
  - 分頁標籤：`compact ? "脈絡" : "脈絡摘要"`，圖示使用 `sparkles`。
  - **底部狀態列** (`WindowFooterView`) 保留 Git 分支與 `+adds -dels` 統計純顯示（移除原本點擊觸發 `onInspectTab?(.diff)` 的按鈕動作）。
  - 移除 `InspectorDiffView.swift` 與 `Controller`／`Agent` 中因 `.diff` 分頁觸發 `includeHunks: true` 的路徑，減少背景 `git diff` hunk 解析開銷；`GitDiffService` 本體保留供底部狀態列統計與 `lmux ask` 的 `gitDiff` 引用使用。
  - **持久化相容**：`Persistence.swift` 既有的 `InspectorTab(rawValue:) ?? .preview` 會自動把舊設定檔中的 `"diff"` 安全降級為 `.preview`，不影響既有使用者升級。
  - **既有測試遷移**：`lmux-apptest` 中 5 個受影響檔案（`LiquidGlassWorkbenchTests`、`InspectorAskTests`、`LiquidGlassTelemetryTests`、`PreviewInteractions`、`AgentHUDUITests`）同步遷移：`.diff` 分頁切換／還原測試改為 `.digest`、移除 `InspectorDiffView` 與 `.diff` `includeHunks` 專屬斷言、`footer-git-button` 改驗純顯示不跳轉，並新增舊設定 `"diff"` → `.preview` 降級測試。

### 5. 不新增手動 UI 設定開關
- **決定**：遵循 YAGNI，macOS 26+ 且 `SystemLanguageModel.default.availability == .available` 時自動運作；其餘環境下「脈絡摘要」分頁顯示清楚的狀態說明，**待確認面板** 靜默沿用原上下文，不增加設定面複雜度。

## Components

1. **`Core/Sources/LmuxSessions/SessionIndex.swift`（Schema 擴充與查詢 API）**
   - 新增資料表 `session_digest_chunks`：
     - `id INTEGER PRIMARY KEY`、`session_id TEXT NOT NULL`、`cwd TEXT NOT NULL`、`start_turn INTEGER NOT NULL`、`end_turn INTEGER NOT NULL`、`start_ts REAL NOT NULL`、`end_ts REAL NOT NULL`、`summary TEXT NOT NULL`、`created_at REAL NOT NULL`。
     - 索引：`idx_digest_chunks_cwd_time ON session_digest_chunks(cwd, end_ts DESC)`、`idx_digest_chunks_session ON session_digest_chunks(session_id, end_turn)`。
   - 新增資料表 `workspace_digest_cache`：
     - 以 canonical `cwd` 為主鍵，儲存總結、最早及最晚來源小塊的結束時間、更新時間。最早來源離開三小時視窗時，該總結失效。
   - 以獨立持久化版本記錄對話來源和工作區小塊集合。從同一個 SQLite 讀取快照取得來源資料與版本，寫回小塊或總結時再於寫入交易內驗證。App 的 History 連線與索引 helper 的連線共用此機制。
   - 摘要排程透過時間索引找出近期回合，再按行號讀取 FTS 文字。既有資料庫須先補建索引，舊版 helper 在遷移後更新的對話則會按來源補建。
   - 隱藏、移至垃圾桶、`purgeCopies`、rewind 和改寫既有回合的重新索引，都會記錄來源身分與受影響的工作目錄，使既有小塊、總結及進行中的推論失效。History 在重新索引或封存還原後送出已提交的失效通知，包含後續交易失敗的情況。`purgeCopies` 在 WAL checkpoint 前清理。
   - 主 transcript 已移走時立即使快取失效，保留剩餘檔案的路徑與檔案身分供重試。History 會在移動失敗時提供重試，實際搬移檔案在 SQLite 寫入交易外執行。
   - GUI 在送出可能移除對話的按鍵前暫停整理舊分支，涵蓋中斷時收回末輪、無 checkpoint 直接 rewind 和最終確認。有歧義時保留抑制，等索引能確認有效分支已排除舊回合。
   - 確認新分支後，Ask 可重新讀取有效分支的回合。缺乏分支身分的整份檔案標題與窗格工具參數會繼續略過，重新開啟資料庫也維持這項限制。

2. **`App/Sources/LmuxUI/History.swift`（Thread-safe 資料庫存取橋接）**
   - 維持 `HistoryModel` 為 `SessionIndex` 唯一擁有者；若 `box.index == nil` 時按需懶開啟 `SessionIndex`。
   - 暴露非同步方法（內部派送至 `HistoryModel.queue` 快速完成）：`pendingDigestBatches(limit:)`、`saveDigestChunk(...)`、`saveWorkspaceOverview(...)`、`recentWorkspaceDigest(cwd:windowSeconds:)`。
   - 在 `refreshNow()`、`purgeCopies`、`moveToTrash`、`setHidden` 完成後通知刷新回呼，驅動 `WorkspaceDigestCoordinator` 與 `AppModel.workspaceDigest` 更新。

3. **`App/Sources/LmuxUI/LocalDigestModel.swift`（本機模型抽象與實作）**
   - 定義 `protocol LocalDigestModel: Sendable`（`availability` / `isAvailable`、`summarizeChunk(turns:)`、`summarizeOverview(chunks:)`）。
   - `#if canImport(FoundationModels)` + `@available(macOS 26, *)` 實作 `AppleIntelligenceDigestModel`，上限 150 個輸出 token，並清洗回傳文字。12 秒到期即回報逾時並要求取消。若模型尚未結束，保留唯一推論名額並丟棄遲到結果。
   - 提供 `UnavailableDigestModel` 供舊版 macOS 與測試環境使用。

4. **`App/Sources/LmuxUI/WorkspaceDigestCoordinator.swift`（背景增量排程器）**
   - 單一串行 `actor`，在 `HistoryModel.refreshNow()` 完成後或低頻計時器（每 2 分鐘）被喚醒。
   - 透過 `HistoryModel` 非同步取出未整理批次 → 在 `HistoryModel.queue` 之外呼叫 `LocalDigestModel` → 透過 `HistoryModel` 寫回 `session_digest_chunks` 與 `workspace_digest_cache` → 通知 `Controller` 重新載入目前 **workspace** 的 `AppModel.workspaceDigest`。
   - App 進入背景／休眠或模型暫時不可用時直接略過，待下次喚醒再續跑。即使沒有新回合，也從資料庫找出仍有近期小塊、但總結缺少、過期或版本落後的工作區。停止排程時先拒絕新工作，再等待已送出的寫入結束。

5. **`App/Sources/LmuxUI/InspectorDigestView.swift` & `RightInspectorView.swift` & `Model.swift` & `Controller.swift` & `WindowFooterView.swift`**
   - `AppModel` 新增 `workspaceDigest: WorkspaceDigestSnapshot?`；`Controller` 在切換 **workspace**、背景整理寫入完成、或對話隱藏／刪除／清除時自動從 `HistoryModel` 非同步重載目前 `cwd` 快取。
   - 新增 `InspectorDigestView`：
     - 頂部顯示目前 **workspace** 的 **工作區脈絡總結** 卡片（附更新時間）。
     - 下方直接列出最近 3 小時的 **對話脈絡小塊** 時間軸卡片（含時間範圍與摘要文字）。
     - 提供 `displayState(for:availability:)` 狀態判斷，涵蓋：正常顯示、尚無近期脈絡快取、本機 Apple Intelligence 不可用／未啟用／未就緒等清楚空狀態提示。
   - 更新 `Model.swift`（`InspectorTab.digest` 取代 `.diff`）與 `RightInspectorView.swift`（移除 `diffContent`、改接 `digestContent`）。
   - 移除 `InspectorDiffView.swift`；清理 `Controller.swift`、`Agent.swift` 中針對 `.diff` 分頁的 `includeHunks` 判斷；`WindowFooterView.swift` 的 Git 統計改為純顯示元件。

6. **`App/Sources/LmuxUI/AskContextBuilder.swift` & `AskSessionStore.swift` & `InspectorAskCards.swift`**
   - `AskSessionContext` 新增選填欄位：`workspaceOverview: String?` 與 `recentDigestChunks: [WorkspaceDigestChunk]`（含時間範圍與摘要文字）。
   - `AskContextBuilder` 將有效快取獨立合併至上下文，不等待原本的 transcript、Git 或引用讀取。建立 Ask 時固定來源對話身分、路徑與 pane 的 canonical cwd。來源失效時清除已開啟或排隊 Ask 的摘要和受影響的原始對話欄位。每次發布非同步結果或啟用排隊的 Ask 時重新檢查來源與有效期。
   - `AskContextCardView` 優先在 **Session 上下文補充** 頂部顯示 **工作區脈絡總結**，並提供預設收合（可點擊展開）的「最近 3 小時時間軸」區塊；無快取時完全維持既有顯示。
