# worker-tab

中央終端機的 AI agent 用 `lmux new-tab --background` 在同一個 workspace 派出 Worker tab，再用 `lmux wait`、`read`、`send`、`close` 管理它；歸屬只有一層，不搶焦點，密碼輸入時拒絕讀寫。

- `worker-tab.feature`：開啟與命名、圖示、讀取與送字、單層歸屬與隔離、分層關閉與 session 資訊。
- `proposal.md`、`design.md`：來自 change `worker-tab`。
- 歸屬與權限的決策：[ADR 0007](../../../docs/adr/0007-single-level-worker-tab-ownership.md)。

`@e2e` 場景由 `App/scripts/apptest.sh --worker-tabs` 驗證。

程式：`App/Sources/LmuxUI/WorkerControl.swift`、`WorkerRead.swift`、`WorkerClose.swift`、`ControlServer.swift`、`Tabs.swift`、`App/Sources/lmux-cli/main.swift`；測試：`App/Sources/lmux-apptest/WorkerTabs*.swift`。
