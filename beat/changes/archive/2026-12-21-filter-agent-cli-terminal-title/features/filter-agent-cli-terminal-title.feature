# language: zh-TW

功能: 過濾終端機標題中的 Agent 啟動與續接指令
  當 lmux 重啟並還原 **workspace** 時，shell 執行續接指令（例如 `claude --resume <id>`、`agy --resume <id>` 或 `codex resume <id>`）會將該指令寫入終端機標題。
  若該 **終端機 tab** 不在 linked worktree 內且未手動命名、也無 **任務名稱**，側欄與 **tab** 標題原本會直接顯示這串指令而非工作目錄名稱。
  本規格確保來自 agent CLI 啟動或續接指令的終端機標題會被過濾，退回顯示目錄名稱，同時保留一般前景指令與手動命名行為。

  作為 會重啟 lmux 並還原多個 Claude Code、Codex 與 **Antigravity** 對話的使用者
  我想要 側欄的 **workspace**、**Tab 子列** 與 **Pane Tab Strip** 不把 agent 續接指令當成顯示名稱
  這樣在重啟後仍能一眼辨識各個 **workspace** 與 **tab**，而不會看到一長串 `--resume` 指令與 UUID

  @happy-path @behavior
  # @covered-by: App/Sources/lmux-apptest/SidebarTabs.swift
  場景: 重啟還原執行 agent 續接指令的終端機 tab 時退回顯示工作目錄名稱
    假設 一個位於一般工作目錄的 **終端機 tab** 尚未有手動名稱與 **任務名稱**
    當 該 **終端機 tab** 的終端機標題為 Claude Code、Codex 或 **Antigravity** 的續接指令（含選項或前置環境變數）
    那麼 該 **workspace**、**Tab 子列** 與 **Pane Tab Strip** 應忽略該指令標題並退回顯示工作目錄的資料夾名稱

  @edge-case @behavior
  # @covered-by: App/Sources/lmux-apptest/SidebarTabs.swift
  場景: 一般前景指令與包含 agent 字樣的非 CLI 標題仍維持顯示
    假設 一個位於一般工作目錄的 **終端機 tab** 尚未有手動名稱與 **任務名稱**
    當 該 **終端機 tab** 的終端機標題為一般前景指令或非 agent CLI 的描述文字
    那麼 該 **workspace** 與 **終端機 tab** 應保留該終端機標題而不退回目錄名稱

  @edge-case @behavior
  # @covered-by: App/Sources/lmux-apptest/SidebarTabs.swift
  場景: 手動重新命名的 tab 與 workspace 不受終端機標題過濾影響
    假設 一個 **終端機 tab** 或 **workspace** 已設定手動名稱
    當 該 **終端機 tab** 的終端機標題為 agent 續接指令
    那麼 該 **終端機 tab** 與 **workspace** 應繼續顯示各自的手動名稱
