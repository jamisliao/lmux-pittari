# 標題列資訊膠囊依內容展開與 Worktree 分頁命名

- **標題列資訊膠囊**：依內容在左右標題列按鈕之間的可用空間自然展開，完整呈現狀態燈、workspace 名稱、Git 分支與工作目錄路徑，窄視窗時維持收合與隱藏保護。
- **linked worktree 分頁命名**：位於 linked git worktree（含子目錄）的終端機 tab 直接採用 worktree 根目錄名稱（手動 Rename Tab 仍優先；一般主倉庫、submodule 與預覽 tab 維持既有規則）。

規格見 [titlebar-chip-and-worktree-tabs.feature](titlebar-chip-and-worktree-tabs.feature)、[titlebar-chip-full-path.feature](titlebar-chip-full-path.feature) 與 [proposal.md](proposal.md)。
