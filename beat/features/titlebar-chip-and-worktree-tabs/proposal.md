# 標題列資訊膠囊依內容展開與 Worktree 分頁命名

## Why

1. **標題列資訊膠囊過早截斷資訊**：目前 **標題列資訊膠囊** 的最大寬度被固定上限鎖住，即使視窗標題列中央仍有大量空白，較長的 **workspace** 名稱、Git 分支名稱與工作目錄路徑仍會同時出現省略號（例如 `beat/a2a-cli… · …nt-to-api-common`），使用者無法一眼看清完整上下文。
2. **多 worktree 並行開發時分頁名稱難以辨識**：在同一個專案下同時開啟多個 **linked worktree** 並運行 Claude Code／Codex 時，**終端機 tab** 標題會被自動產生的 session 標題、終端機標題或前景程式名稱取代，無法直接從 **Pane Tab Strip** 與側欄 Tab 子列辨識該分頁對應的 worktree。

## What Changes

1. **標題列資訊膠囊依內容自適應寬度**
   - 移除 **標題列資訊膠囊** 的固定寬度上限，改以左右標題列按鈕群組之間的可用空間為上限，讓膠囊依內容自然展開以顯示完整資訊。
   - 保留窄視窗保護機制：空間不足時依既有規則逐步收合路徑與分支，並在極窄視窗時自動隱藏，不與左右按鈕重疊；膠囊外的透明區域仍維持標題列拖曳與雙擊行為。
2. **終端機 tab 直接採用 linked worktree 名稱**
   - 偵測 **終端機 tab** 的工作目錄是否位於 **linked worktree**（包含其子目錄），並以該 worktree 的根目錄名稱作為分頁標題。
   - 標題優先順序調整為：`手動 Rename Tab` > `linked worktree 名稱` > `自動 session 標題` > `終端機標題 / 資料夾名稱`。
   - **預覽 tab** 維持顯示檔名；一般 Git 主倉庫與 submodule 維持既有命名規則；在 **linked worktree** 中且未手動改名時，即使分頁名稱與 **workspace** 相同，也不會被前景程式名稱覆蓋。

## Impact

- `App/Sources/LmuxUI/RootView.swift`：調整 **標題列資訊膠囊** 寬度上限計算。
- `App/Sources/LmuxUI/GitBranch.swift`：擴充 Git 目錄解析以區分 **linked worktree**、主倉庫與 submodule 並取得 worktree 名稱。
- `App/Sources/LmuxUI/Model.swift`、`App/Sources/LmuxUI/Controller.swift`：於 `Pane` 保存並同步 worktree 名稱，更新 `headerTitle` 與 `Workspace.headerTitles` 規則。
- `App/Sources/lmux-apptest/LiquidGlass.swift`、`App/Sources/lmux-apptest/P2Tests.swift`：補齊寬視窗膠囊展開與 **linked worktree** 分頁命名驗收測試。
