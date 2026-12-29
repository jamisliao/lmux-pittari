# 每個 workspace 各自記住右側 Inspector 的開關

**做法：** 開關與「問答暫時展開」標記存在 `Workspace`。`AppModel.inspectorVisible` 與 `inspectorAutoOpenedByAsk` 改成讀寫目前選取的 workspace，現有呼叫端不變。

- [x] `Model.swift`：`Workspace` 加兩個欄位；`AppModel` 改成計算屬性；加入新 workspace 時沿用目前的開關
- [x] `Persistence.swift`：`WorkspaceState.inspectorVisible`（可省略）；沒有這個欄位時用檔案的共用值
- [x] `Controller.swift`：切換到展開的 workspace 時，重新載入過期的脈絡摘要
- [x] 測試：`InspectorPerWorkspaceTests.swift`、`InspectorAskTests.swift`、`LiquidGlassWorkbenchTests.swift`
- [x] 執行 `apptest.sh --inspector-ask`、`--liquid-glass`、`--quick`
