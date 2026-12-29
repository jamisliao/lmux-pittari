# per-workspace-inspector

每個 workspace 各自記住右側 Inspector 的開關。寬度與分頁仍由整個視窗共用。

- `per-workspace-inspector.feature`：切換 workspace 時照各自的狀態顯示、新 workspace 沿用目前的開關、重開 lmux 後維持各自的開關、舊版面檔的處理，以及問答暫時展開不影響其他 workspace。

由 `App/scripts/apptest.sh --liquid-glass` 與 `--inspector-ask` 驗證。

程式：`App/Sources/LmuxUI/Model.swift`、`Persistence.swift`、`Controller.swift`；測試：`App/Sources/lmux-apptest/InspectorPerWorkspaceTests.swift`、`LiquidGlassWorkbenchTests.swift`、`InspectorAskTests.swift`。
