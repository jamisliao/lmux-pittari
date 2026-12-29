# language: zh-TW

功能: 每個 workspace 各自記住右側 Inspector 的開關
  **右側 Inspector** 原本整個視窗共用一個開關，在一個 **workspace** 收合，其他 **workspace** 也跟著收合。
  本規格讓每個 **workspace** 記住自己的開關，切換 **workspace** 時照各自的狀態顯示。

  作為 同時開著多個 workspace 的使用者
  我想要 只在需要的 **workspace** 顯示 **右側 Inspector**
  這樣 其他 **workspace** 的終端機可以用滿整個寬度

  關鍵決策:
    **由使用者決定，不依內容自動開關**：使用者 2026-12-28 選擇各自記住，不採用「有內容才顯示」。
    **寬度與分頁維持共用**：只有開關跟著 **workspace**。
    **新 workspace 沿用目前的開關**：建立當下選取的 **workspace** 是開的就開，是關的就關。
    **問答的暫時展開不算使用者的選擇**：不存檔，也不影響新 **workspace**。

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/InspectorPerWorkspaceTests.swift
  場景: 收合只影響目前的 workspace
    假設 **workspace** A 與 B 的 **右側 Inspector** 都是展開的
    當 使用者在 A 收合 **右側 Inspector**
    而且 使用者切換到 B
    那麼 **右側 Inspector** 是展開的
    當 使用者切換回 A
    那麼 **右側 Inspector** 是收合的

  @behavior @happy-path
  # @covered-by: App/Sources/lmux-apptest/InspectorPerWorkspaceTests.swift
  場景: 新 workspace 沿用目前的開關
    假設 目前 **workspace** 的 **右側 Inspector** 是收合的
    當 使用者建立新的 **workspace**
    那麼 新 **workspace** 的 **右側 Inspector** 是收合的
    當 使用者在新 **workspace** 展開 **右側 Inspector**
    那麼 原本的 **workspace** 仍然是收合的

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/LiquidGlassWorkbenchTests.swift
  場景: 重開 lmux 後維持各自的開關
    假設 選取中的 **workspace** 展開 **右側 Inspector**，另一個 **workspace** 收合
    當 使用者重開 lmux
    那麼 兩個 **workspace** 維持各自的開關

  @behavior @edge-case
  # @covered-by: App/Sources/lmux-apptest/InspectorPerWorkspaceTests.swift
  場景: 舊版面檔只有一個共用開關
    假設 版面檔由舊版 lmux 寫入，只記錄一個共用的收合狀態
    當 lmux 讀取這個版面檔
    那麼 每個 **workspace** 的 **右側 Inspector** 都是收合的

  @e2e @edge-case
  # @covered-by: App/Sources/lmux-apptest/InspectorAskTests.swift
  場景: 問答暫時展開不影響其他 workspace
    假設 **workspace** A 的 **右側 Inspector** 是收合的，B 是展開的
    而且 A 有未完成的 **問答工作階段**，所以 A 暫時展開 **待確認面板**
    當 使用者切換到 B，而且 A 的 **問答工作階段** 結束
    那麼 B 的 **右側 Inspector** 仍然是展開的
    當 使用者切換回 A
    那麼 A 的 **右側 Inspector** 是收合的
