# language: zh-TW
功能: 以本機 Apple Intelligence 背景整理近期對話脈絡，於右側 Inspector「脈絡摘要」與待確認面板呈現

  透過 macOS 本機 Apple Intelligence 在背景增量整理各 **workspace** 的對話紀錄，
  產出 **對話脈絡小塊** 與 **工作區脈絡總結** 並快取於本機索引資料庫；
  將 **右側 Inspector** 原本的「變更 (Diff)」分頁替換為「脈絡摘要」分頁，
  並同步供應給 **待確認面板** 的 **Session 上下文補充**，
  使開發者在零等待與零外部 Token 下，隨時或作答時都能數秒內掌握近期完整脈絡（含跨 `/clear`）。

  作為 同時切換多個 Claude Code 與 Codex **workspace** 的開發者
  我想要 在 **右側 Inspector** 的「脈絡摘要」分頁與 **待確認面板** 裡，直接看到本機預先整理好的近期脈絡總結與時間軸
  這樣切換工作區或離開一段時間回來時，就能快速理解背景

  架構流程:
    Claude / Codex 對話紀錄 ──(增量索引)──▶ sessions.db
                                                │ (背景單一佇列 + 本機 Apple Intelligence)
                                                ▼
                                     對話脈絡小塊 + 工作區脈絡總結 (快取)
                                                │ (0 ms SQLite 讀取，cwd + 近期時間窗)
                        ┌───────────────────────┴───────────────────────┐
                        ▼                                               ▼
        右側 Inspector「脈絡摘要」分頁                      待確認面板（Session 上下文補充）

  關鍵決策:
    **讀寫完全分離**：所有本機推論均在背景單一佇列執行，開啟分頁或面板時僅做毫秒級資料庫讀取。
    **以工作區路徑與近期時間窗彙整**：同一 **workspace** 內跨 `/clear` 新對話仍串接於同一時間軸，跨 **workspace** 嚴格隔離。
    **純文字輸出與安全降級**。本機模型不可用、逾時或輸出異常時跳過該次寫入。推論逾時時保留有效快取。「脈絡摘要」在沒有有效內容時顯示目前狀態。**待確認面板** 在模型可用且已有有效總結時顯示總結與時間軸，其餘情況沿用原上下文。

  背景:
    假設 lmux 應用程式已啟動並掛載本機對話索引資料庫，且存在一個作用中的 **workspace** 與 **終端機 tab**

  # ===========================================================================
  # 1. 背景增量整理、跨對話串接與隱私清理
  # ===========================================================================

  @behavior @happy-path
  # @covered-by: App/Sources/lmux-apptest/WorkspaceDigestCoordinatorTests.swift
  場景: 背景增量整理新對話回合並更新工作區脈絡總結
    假設 系統支援且已就緒本機 Apple Intelligence 摘要服務
    而且 該 **workspace** 的對話索引已累積尚未整理的新對話回合
    當 背景脈絡整理排程執行一輪增量整理
    那麼 系統應將尚未整理的回合壓縮為帶時間範圍的 **對話脈絡小塊** 並寫入本機索引資料庫
    而且 系統應依據該 **workspace** 近期時間窗內的 **對話脈絡小塊**，更新並快取 **工作區脈絡總結**
    而且 已整理過的回合在下一輪排程中不應被重複送交模型推論

  @behavior @happy-path
  # @covered-by: Core/Tests/LmuxSessionsTests/WorkspaceDigestTests.swift
  場景: 同一 workspace 執行清除重開新對話後仍保留近期脈絡時間軸
    假設 該 **workspace** 先前的對話已於近期時間窗內產出 **對話脈絡小塊**
    而且 使用者於同一 **workspace** 清除並開始新對話，新對話亦產出新的 **對話脈絡小塊**
    當 系統為該 **workspace** 查詢近期脈絡供「脈絡摘要」分頁或 **問答工作階段** 使用
    那麼 查詢結果應依時間順序包含新舊兩段對話的 **對話脈絡小塊** 與更新後的 **工作區脈絡總結**
    而且 超過近期時間窗的舊小塊與其他 **workspace** 的小塊不應混入結果

  @behavior @error-handling
  # @covered-by: App/Sources/lmux-apptest/WorkspaceDigestCoordinatorTests.swift
  場景: 本機模型不可用、逾時或輸出異常時背景整理安全跳過寫入
    假設 本機 Apple Intelligence 處於不支援、未啟用、模型尚未就緒、推論逾時或回傳異常內容的狀態
    當 背景脈絡整理排程嘗試執行增量整理
    那麼 系統應記錄失敗並跳過該次寫入，不應阻塞主執行緒、不應顯示錯誤彈窗且不應寫入損毀摘要

  @behavior @edge-case
  # @covered-by: Core/Tests/LmuxSessionsTests/WorkspaceDigestTests.swift
  場景: 隱藏、遺忘或刪除對話紀錄時同步清除對應的脈絡小塊與快取
    假設 某個對話已於本機索引資料庫存有 **對話脈絡小塊** 與關聯的 **工作區脈絡總結**
    當 使用者對該對話執行隱藏、遺忘、移至垃圾桶或清除操作
    那麼 系統應同步刪除該對話的 **對話脈絡小塊**，並使對應 **workspace** 的 **工作區脈絡總結** 失效或重建
    而且 已隱藏或清除對話的文字內容不應再出現於「脈絡摘要」分頁與 **Session 上下文補充** 中

  # ===========================================================================
  # 2. 右側 Inspector「脈絡摘要」分頁取代「變更 (Diff)」分頁
  # ===========================================================================

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/LiquidGlassWorkbenchTests.swift
  場景: 右側 Inspector 移除 Diff 分頁並於脈絡摘要分頁零延遲顯示總結與時間軸
    假設 該 **workspace** 的本機索引資料庫已有快取的 **工作區脈絡總結** 與多則近期 **對話脈絡小塊**
    當 使用者檢視 **右側 Inspector** 並切換至「脈絡摘要」分頁
    那麼 **右側 Inspector** 應不再提供「變更 (Diff)」分頁
    而且 「脈絡摘要」分頁應立即顯示該 **workspace** 的 **工作區脈絡總結** 與近期 **對話脈絡小塊** 時間軸，不得於切換當下阻塞等待模型推論
    而且 切換至其他 **workspace** 時，「脈絡摘要」分頁應隨即切換為目標 **workspace** 的快取內容

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/WorkspaceDigestViewTests.swift
  場景: 脈絡摘要分頁在任何模型狀態下顯示有效快取
    假設 目前 **workspace** 有有效的 **工作區脈絡總結** 或近期 **對話脈絡小塊** 快取
    當 使用者切換至 **右側 Inspector** 的「脈絡摘要」分頁
    那麼 無論本機模型是否可用，分頁都應立即顯示已快取的有效總結、時間軸或兩者

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/WorkspaceDigestViewTests.swift
  場景: 脈絡摘要分頁僅在沒有有效快取時依模型狀態顯示提示
    假設 目前 **workspace** 同時缺少有效的 **工作區脈絡總結** 與近期 **對話脈絡小塊**
    當 使用者切換至 **右側 Inspector** 的「脈絡摘要」分頁
    那麼 分頁應在模型可用時顯示「尚無近期脈絡摘要」，並在模型不可用時說明原因
    而且 分頁應在原處立即顯示提示，不應阻塞主執行緒或顯示錯誤彈窗

  @behavior @happy-path
  # @covered-by: App/Sources/lmux-apptest/LiquidGlassWorkbenchTests.swift
  場景: 底部狀態列保留 Git 變更統計純顯示且不再跳轉至 Diff 分頁
    假設 目前 **workspace** 位於 Git 版本控制目錄並具有工作區變更統計
    當 視窗渲染 **底部狀態列**
    那麼 **底部狀態列** 應持續顯示 Git 分支與增刪行數統計，但不再提供點擊開啟 Diff 分頁的跳轉互動

  # ===========================================================================
  # 3. 待確認面板零延遲呈現與靜默降級
  # ===========================================================================

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/WorkspaceDigestRuntimeTests.swift
  場景: 開啟待確認面板時零延遲顯示工作區脈絡總結與可展開時間軸
    假設 該 **workspace** 的本機索引資料庫已有快取的 **工作區脈絡總結** 與多則近期 **對話脈絡小塊**
    當 來源 **終端機 tab** 發起新的 **問答工作階段** 並展開 **待確認面板**
    那麼 **Session 上下文補充** 應立即顯示 **工作區脈絡總結**，不得於開啟面板當下阻塞等待模型推論
    而且 使用者應可展開檢視該 **workspace** 的近期 **對話脈絡小塊** 時間軸

  @behavior @error-handling
  # @covered-by: App/Sources/lmux-apptest/WorkspaceDigestAskTests.swift
  場景: 本機模型不可用或尚無快取時待確認面板靜默降級回現有上下文補充
    假設 本機 Apple Intelligence 不可用，或目前 **workspace** 尚無快取的 **工作區脈絡總結**
    當 來源 **終端機 tab** 發起新的 **問答工作階段** 並展開 **待確認面板**
    那麼 **待確認面板** 的 **Session 上下文補充** 應靜默維持既有零 Token 原始對話摘要行為，不顯示錯誤訊息
