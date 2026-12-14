# language: zh-TW

功能: 標題列資訊膠囊依內容展開與 Worktree 分頁命名
  身為同時在多個 Git worktree 開發的 lmux 使用者
  我想要 標題列資訊膠囊能依內容展開顯示完整資訊，且在 linked worktree 中的終端機 tab 直接以 worktree 名稱命名
  以便於 不必猜測被截斷的分支與路徑，並能一眼辨識各個分頁對應的 worktree

  @happy-path @e2e
  場景: 視窗標題列空間充足時標題列資訊膠囊依內容展開顯示完整資訊
    假設 目前選取的 **workspace** 具有較長的名稱、Git 分支名稱與工作目錄路徑
    而且 視窗寬度足以在左右標題列按鈕之間容納完整內容
    當 畫面完成標題列版面配置
    那麼 **標題列資訊膠囊** 應依內容自然展開以完整呈現狀態燈、名稱、分支與路徑
    而且 不應與左右兩側標題列按鈕重疊
    而且 膠囊外側空白區域仍可正常穿透作為標題列拖曳區

  @edge-case @e2e
  場景: 視窗縮窄時標題列資訊膠囊仍維持優雅降級與隱藏保護
    假設 目前選取的 **workspace** 同時具有名稱、Git 分支與工作目錄路徑
    當 使用者將視窗寬度縮窄至無法容納全部資訊
    那麼 **標題列資訊膠囊** 應在可用寬度內收合次要資訊而不重疊按鈕
    而且 當可用寬度過窄時自動隱藏

  @happy-path @behavior
  場景: 位於 linked worktree 的終端機 tab 直接顯示 worktree 名稱
    假設 一個 **終端機 tab** 位於 **linked worktree** 根目錄或其子目錄
    而且 該分頁已有自動產生的 session 標題或終端機執行標題，且未手動重新命名
    當 系統更新該 **workspace** 的分頁標題
    那麼 **Pane Tab Strip** 與側欄 Tab 子列應直接顯示該 **linked worktree** 的名稱
    而且 即使該名稱與 **workspace** 標題相同，也不應被前景程式名稱覆蓋

  @happy-path @behavior
  場景: 手動重新命名分頁優先於 linked worktree 名稱且清除後恢復
    假設 一個 **終端機 tab** 位於 **linked worktree** 內
    當 使用者手動將該 **tab** 重新命名為自訂名稱
    那麼 該 **tab** 應顯示使用者輸入的自訂名稱
    當 使用者清除該 **tab** 的自訂名稱
    那麼 該 **tab** 應恢復顯示 **linked worktree** 的名稱

  @edge-case @behavior
  場景: 一般 Git 主倉庫、submodule 與預覽 tab 維持既有命名規則
    假設 一個 **終端機 tab** 位於一般 Git 主倉庫或 Git submodule 內
    而且 另開一個位於 **linked worktree** 內檔案的 **預覽 tab**
    當 系統更新各分頁標題
    那麼 主倉庫與 submodule 內的 **終端機 tab** 應維持既有標題規則而不套用 worktree 名稱
    而且 **預覽 tab** 應繼續顯示檔案名稱
