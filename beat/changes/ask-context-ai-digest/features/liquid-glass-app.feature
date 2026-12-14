# language: zh-TW
功能: 正式 App 1:1 Apple Liquid Glass 雙欄工作台與 Agent 遙測管線

  將 lmux 正式 macOS App 的視覺與工作流 1:1 對齊設計原型：採用淺色 High-Key Crystal 與深色 Obsidian Midnight
  雙主題玻璃設計系統，建構包含統一玻璃標題列（置中 **workspace** 資訊膠囊）、左側玻璃欄（彩色條紋卡片、
  狀態藥丸、歷史搜尋、**通知 bar**）、中央圓角分割終端（整合 **Pane Tab Strip** 與聚焦光環）、
  可調寬 **右側 Inspector**（即時預覽／文件／脈絡摘要／執行記錄／終端機）與全寬 **底部狀態列**；並透過 `Core` 層補齊真實的
  **Agent 遙測** 與背景 Git 狀態統計，同時在拖曳調整與視窗縮放期間啟動 **拖曳降級** 維持流暢體驗。

  作為 同時協作多個 Claude Code 與 Codex **workspace** 的開發者
  我想要 在正式 lmux App 擁有 1:1 通透的 Apple Liquid Glass 三欄工作台、即時預覽／脈絡摘要／工具執行 Inspector 與底部 Token／Git 監控
  這樣就能在不離開終端工作流的前提下即時掌握近期工作脈絡、預覽成果與上下文耗量

  架構流程:
    ┌──────────────────────── Unified Glass Titlebar ────────────────────────┐
    │ [紅黃綠燈] [左側欄開關] [鈴鐺+角標] [+]  ┃ [置中 Workspace 膠囊] ┃ [分割] [右側欄] │
    ├───────────────┬────────────────────────────────────────┬───────────────┤
    │ 左側邊欄       │ 中央終端畫布（圓角卡片＋焦點光暈）       │ 右側 Inspector │
    │ - 工作區清單   │ ┌─ Pane Tab Strip (圓點/分頁/+/分割) ─┐ │ [預覽|脈絡|執行]│
    │ - 狀態篩選     │ │ libghostty Metal 終端表面            │ │  WKWebView /   │
    │ - History 搜尋 │ └────────────────────────────────────┘ │  脈絡摘要 /    │
    │ - 通知 bar     │                                        │  Token & Tool  │
    ├───────────────┴────────────────────────────────────────┴───────────────┤
    │ 全寬底部狀態列：Agent 狀態 │ 模型／用量 │ Context Progress │ Git │ 預覽/⌥⌘B│
    └────────────────────────────────────────────────────────────────────────┘
         ▲
         └── Core/LmuxHooks + Core/LmuxTranscript（模型 / Usage / Tool 串流）+ GitDiffService

  契約與資料來源:
    | 元件區塊 | 真實資料來源 | 空狀態／降級表現 |
    | **workspace** 卡片與膠囊 | `AppModel`、Git 分支與最近 agent 狀態／摘要 | 無執行中 agent 時顯示閒置與目錄名稱 |
    | **右側 Inspector**「即時預覽」 | `PreviewScheme` / `PreviewView` 與工作區檔案掃描 | 無開啟檔案時顯示工作區常見 **可預覽檔案** 列表 |
    | **右側 Inspector**「脈絡摘要」 | `sessions.db`（**工作區脈絡總結** 與 **對話脈絡小塊** 快取） | 無論模型是否可用，皆顯示有效的快取總結或時間軸。兩者皆缺時，依模型是否可用顯示空狀態或說明不可用的原因 |
    | **右側 Inspector**「執行記錄」與 **底部狀態列** | Hook 即時事件與 Transcript / Rollout 增量 usage | 無作用中 agent 時顯示無作用中工作階段（`—`） |

  關鍵決策:
    **單一面板玻璃材質 + 半透明覆層模擬卡片**：不在捲動清單列與小卡片上逐一掛載系統模糊材質，維持終端與捲動流暢度。
    **遙測雙軌彙整**：Tool Call 開始與結束走 Hook 即時事件以達亞秒更新，模型與 Token／Context 用量增量讀取 JSONL 紀錄。
    **雙主題一致可讀**：High-Key Crystal 淺色高透玻璃與 Obsidian Midnight 深色玻璃皆確保文字與狀態徽章符合無障礙對比。

  背景:
    假設 使用者啟動正式 lmux App，左側欄、**通知 bar** 與 **右側 Inspector** 預設為展開狀態

  # ===========================================================================
  # 1. 雙主題 Apple Liquid Glass 視覺系統與無障礙降級
  # ===========================================================================

  @behavior @happy-path
  # @covered-by: App/scripts/liquid-glass-app-check.swift
  場景: 淺色與深色外觀具備 1:1 液態玻璃設計 Token 與無障礙對比
    當 系統外觀分別切換為淺色 High-Key Crystal 與深色 Obsidian Midnight 模式
    那麼 視窗背景、標題列、雙側邊欄、玻璃卡片邊框、高光亮邊與 **Pane Tab Strip** 皆應解析出對應主題色彩
    而且 **workspace** 選取卡片、狀態藥丸、搜尋列與 **底部狀態列** 文字對比度皆應符合無障礙閱讀標準

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/LiquidGlassWorkbenchTests.swift
  場景: 玻璃背景顯示毛玻璃與高光邊緣，開啟減少透明度時切換為不透明實底
    假設 系統目前未開啟「減少透明度」且未設定跟隨終端機底色
    那麼 左側邊欄與 **右側 Inspector** 背景應啟用系統毛玻璃材質並顯示物理高光邊緣
    當 系統開啟「減少透明度」或進入不透明降級模式
    那麼 所有玻璃邊欄應停用即時毛玻璃混合並切換為對應主題的不透明實底

  @e2e @edge-case
  # @covered-by: App/Sources/lmux-apptest/LiquidGlassWorkbenchTests.swift
  場景: 系統開啟減少動態效果時縮短過渡並停止呼吸動畫
    當 系統開啟「減少動態效果」
    那麼 側邊欄展開收合、卡片交互與注意力指示器的動態過渡時間應自動歸零或停用

  # ===========================================================================
  # 2. Titlebar、左側玻璃卡片、中央 Pane Tab Strip 與底部狀態列版面
  # ===========================================================================

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/LiquidGlass.swift
  場景: 標題列置中顯示目前 workspace 資訊膠囊與快速操作按鈕
    假設 目前選取的 **workspace** 名稱為 "lmux-app" 且位於 Git 分支與工作目錄
    當 視窗完成排版與外觀更新
    那麼 統一玻璃標題列左側應顯示左側欄開關鈕、通知鈴鐺與新增 **workspace** 按鈕
    而且 標題列中央應顯示包含狀態燈、名稱、分支與路徑的置中資訊膠囊
    而且 標題列右側應顯示分割控制鈕與 **右側 Inspector** 開關鈕

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/LiquidGlass.swift
  場景: 左側 workspace 卡片顯示彩色識別條與狀態藥丸並保留多選與排序
    假設 側邊欄存在多個處於不同執行狀態的 **workspace**
    當 側邊欄渲染清單與搜尋區
    那麼 每張 **workspace** 卡片應顯示左側垂直彩色識別條、右側狀態藥丸、最近訊息摘要與時間，且保留多選點擊與拖曳排序能力
    而且 歷史搜尋輸入框應位於 **通知 bar** 上方，並可透過標題列篩選鈕切換清單過濾狀態
    而且 **通知 bar** 應顯示未讀藍點、調整手把膠囊與圓角玻璃 **通知卡片**

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/LiquidGlass.swift
  場景: 中央終端窗格顯示圓角卡片、玻璃外框與 Pane Tab Strip
    假設 目前 **workspace** 包含分割窗格與多個分頁
    當 使用者在分割窗格間切換焦點
    那麼 每個分割格應顯示圓角卡片細緻玻璃外框（不顯示藍色聚焦框）與頂部的 **Pane Tab Strip**（含分頁標籤、新增按鈕與分割操作）
    而且 分割格間切換焦點時應由 **Pane Tab Strip** 與標題列狀態區分焦點，非焦點且需輸入的分割格保留琥珀色通知光環

  # ===========================================================================
  # 3. Core Agent 遙測管線（Token 用量與 Tool Call 即時串流）
  # ===========================================================================

  @behavior @happy-path
  # @covered-by: Core/Tests/LmuxTranscriptTests/AgentTelemetryTests.swift
  場景: 增量解析 Claude 與 Codex 對話紀錄取得模型、Turn 與 Token 用量
    假設 一個對話紀錄檔包含多輪對話、模型名稱、輸入／快取／輸出 token 統計或 context 上限資訊
    當 遙測解析器讀取初始內容與後續新增行
    那麼 **Agent 遙測** 應回報正確的模型名稱、累積 Turn 次數與 Context Window 已用及上限數量
    而且 後續增量追加對話行時應只處理新增資料並更新最新指標

  @behavior @edge-case
  # @covered-by: Core/Tests/LmuxTranscriptTests/AgentTelemetryTests.swift
  場景: 對話紀錄缺少用量欄位或格式損毀行時安全降級不拋錯
    假設 對話紀錄檔包含尚未產生 usage 的初始訊息或單行不完整 JSON
    當 遙測解析器處理該檔案
    那麼 解析器應略過異常行並維持已完成輪次的正確數值，不應發生崩潰或回報負值

  @behavior @happy-path
  # @covered-by: Core/Tests/LmuxHooksTests/ToolCallStreamTests.swift
  # @covered-by: App/Sources/lmux-apptest/LiquidGlassTelemetryTests.swift
  場景: Hook 即時工具事件與終止事件更新即時 Tool Call 串流與狀態
    假設 一個 **終端機 tab** 正在執行編碼代理人
    當 依序收到 `PreToolUse` 與 `PostToolUse`（或 `PostToolUseFailure`）事件
    那麼 工具呼叫串流應記錄工具名稱、簡要目標參數、耗時與執行結果（完成或失敗）
    而且 **右側 Inspector**「執行記錄」應顯示 Turn 數並反映最新工具狀態

  # ===========================================================================
  # 4. 右側 Inspector 三分頁與底部狀態列互動導覽
  # ===========================================================================

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/LiquidGlass.swift
  # @covered-by: App/Sources/lmux-apptest/LiquidGlassWorkbenchTests.swift
  場景: 透過快捷鍵與標題列／狀態列控制右側 Inspector 展開、收合與分頁切換
    當 使用者點擊標題列右側鈕、**底部狀態列** 快捷鈕或按下 ⌥⌘B 快捷鍵
    那麼 **右側 Inspector** 應在展開與收合之間切換，並保留寬度與所選分頁狀態
    當 使用者點擊 **底部狀態列** 的「模型／Context 區」
    那麼 **右側 Inspector** 應自動展開並直接切換至「執行記錄」分頁
    而且 **底部狀態列** 的「Git 變更區」應維持純顯示，點擊不應切換分頁

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/LiquidGlassWorkbenchTests.swift
  # @covered-by: App/Sources/lmux-apptest/PreviewInteractions.swift
  場景: 右側 Inspector 即時預覽支援檔案切換、重整與雙軌開啟
    假設 目前 **workspace** 目錄內包含多種 **可預覽檔案**
    當 使用者在 **右側 Inspector** 的「即時預覽」透過 ⌘-click 或點擊上一頁／下一頁／重新整理
    那麼 預覽位址列應同步更新檔名與即時狀態標籤，且預覽內容區應重新渲染該檔案
    當 使用者在預覽控制列點選外部開啟按鈕
    那麼 系統應透過現有外部連結保護規則嘗試開啟該資源

  @behavior @happy-path
  # @covered-by: App/Sources/lmux-apptest/LiquidGlassTelemetryTests.swift
  場景: Git Diff 服務讀取工作區變更統計與檔案 hunks，非 Git 目錄呈現空狀態
    假設 一個 Git 工作目錄有已修改檔案與加減行變更
    當 Git Diff 服務完成背景查詢
    那麼 應回傳正確分支名稱、總計增刪行數、檔案清單與 Diff hunks
    當 切換到非 Git 倉庫的普通資料夾或無任何作用中 Agent
    那麼 **右側 Inspector**「執行記錄」以及 **底部狀態列** 應顯示清晰的空狀態而非過時資料

  @e2e @edge-case
  # @covered-by: App/Sources/lmux-apptest/LiquidGlassWorkbenchTests.swift
  場景: 切換不同 workspace 時右側 Inspector 與底部狀態列同步切換上下文
    假設 使用者建立了兩個指向不同目錄與 Git 分支的 **workspace**
    當 使用者在左側欄切換選取的 **workspace**
    那麼 **底部狀態列**、標題列置中膠囊、「脈絡摘要」分頁與「即時預覽」檔案列表應同步更新為新 **workspace** 的狀態

  # ===========================================================================
  # 5. 全面板拖曳降級與失焦安全恢復
  # ===========================================================================

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/LiquidGlassWorkbenchTests.swift
  場景大綱: 拖曳調整左右側邊欄、分割線、通知 bar 或視窗縮放期間啟動拖曳降級
    當 使用者開始拖曳 <調整目標>
    那麼 所有玻璃背景應立即進入 **拖曳降級** 狀態，並在最小／最大範圍限制內更新尺寸
    當 使用者放開滑鼠結束拖曳
    那麼 **拖曳降級** 應立即結束並恢復雙側邊欄與標題列毛玻璃效果

    例子:
      | 調整目標               |
      | 左側邊欄寬度手把       |
      | 右側 Inspector 寬度手把 |
      | 通知 bar 高度手把      |
      | 中央窗格分割線         |
      | 視窗邊緣縮放           |

  @e2e @error-handling
  # @covered-by: App/Sources/lmux-apptest/LiquidGlassWorkbenchTests.swift
  場景: 拖曳途中視窗或應用程式失去焦點時自動清除拖曳降級
    假設 使用者正在拖曳 **右側 Inspector** 或 **通知 bar** 的調整手把並處於 **拖曳降級** 狀態
    當 視窗失去焦點、應用程式轉入背景或拖曳手把從視圖樹移除
    那麼 系統應自動解除 **拖曳降級** 與手把高亮，且下一次重新拖曳時仍可正常進入 **拖曳降級**
