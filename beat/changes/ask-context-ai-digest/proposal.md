# Proposal: ask-context-ai-digest

## Why

目前使用者在多個 **workspace** 之間切換、離開一段時間再回來工作，或中途執行過 `/clear` 開啟新對話時，難以在數秒內回憶「這幾小時完成了什麼、現在為何卡在這題」：
- **右側 Inspector** 原本的「變更 (Diff)」分頁在日常工作流中較少使用，而使用者更需要一個常駐入口隨時查看各 **workspace** 的近期工作脈絡。
- **待確認面板** 中的 **Session 上下文補充** 僅直接截取當前單一對話的原始輪次文字，既零碎又會在 `/clear` 後斷開前情脈絡。

macOS 26+ 內建的本機 Apple Intelligence（`FoundationModels`）可離線、免費且不消耗外部 LLM Token 完成短文本整理。透過背景增量整理並快取至現有 `sessions.db`，即可同時支援 **右側 Inspector** 獨立「脈絡摘要」分頁與 **待確認面板** 零延遲呈現。

## What Changes

- **背景增量整理**：在現有本機索引流程旁新增單一背景佇列，定期以本機 Apple Intelligence 將尚未整理的 Claude Code 與 Codex 對話回合壓縮為帶時間戳的 **對話脈絡小塊**，存入 `sessions.db`。
- **工作區近期脈絡總結**：每當某個 **workspace** 產出新的 **對話脈絡小塊**，順手彙整該 **workspace** 最近 3 小時內的小塊（包含跨 `/clear` 的先前對話），產出 2 句 **工作區脈絡總結** 並寫入快取。
- **移除「變更 (Diff)」分頁並改為「脈絡摘要」分頁**。原位置改為「脈絡摘要」（精簡標籤為 `脈絡`），立即顯示目前 **workspace** 有效的 **工作區脈絡總結** 或近期 **對話脈絡小塊** 時間軸。兩者皆缺時，依模型是否可用顯示空狀態或說明不可用的原因。
- **底部狀態列 Git 統計改為純顯示**：**底部狀態列** 保留 Git 分支與 `+adds -dels` 變更統計顯示，但移除點擊開啟 Diff 分頁的跳轉互動。
- **零延遲接軌待確認面板**：`lmux ask` 開啟 **待確認面板** 時，直接從 `sessions.db` 讀取快取，在 **Session 上下文補充** 中顯示 **工作區脈絡總結** 與可展開的近期 **對話脈絡小塊** 時間軸，不於開啟當下現場推論。
- **安全降級與隔離**。推論逾時時保留有效快取，等候下次背景重試。**右側 Inspector** 繼續顯示有效小塊或總結，沒有有效內容時顯示目前狀態。**待確認面板** 在模型可用且已有有效總結時顯示總結和時間軸，其餘情況沿用原本的 **Session 上下文補充**。功能預設自動啟用。

## Impact

- **Core (`LmuxSessions`)**：在 `sessions.db` 新增 **對話脈絡小塊** 與 **工作區脈絡總結** 快取資料表及查詢／清理介面；沿用既有 `forget` / `moveToTrash` / `purge` 隱私清理語意。
- **App (`LmuxUI`)**：
  - 新增本機 Apple Intelligence 摘要服務（protocol 隔離，供測試注入 mock）與背景排程器。
  - 將 `InspectorTab.diff` 替換為 `InspectorTab.digest`，移除 `InspectorDiffView` 與專為 Diff 分頁觸發的 `includeHunks` 查詢，改為 `InspectorDigestView`；`WindowFooterView` 的 Git 統計改為純顯示；保留 `GitDiffService` 供底部狀態列統計與 `lmux ask` 的 Diff 引用使用。
  - 擴充 `AskContextBuilder`、`AskSessionContext` 與 `AskContextCardView`。
- **效能與相容性**：維持 `.macOS(.v14)` deployment target，透過 `#if canImport(FoundationModels)` 與 `@available(macOS 26, *)` 隔離；單一背景佇列＋單次輸出 token 上限與逾時保護，不影響終端機 60fps 渲染與既有測試基線；舊版持久化設定若存有 `inspectorTab == "diff"` 時自動安全降級為 `.preview`。
- **範圍外**：本次不包含 `lmux-command` 指令 AI 檢查，也不新增手動設定開關。
