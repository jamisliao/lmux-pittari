# language: zh-TW
功能: 讓對話自動透過 new-tab 開啟並管理同 workspace 的 Worker tab

  在 lmux 中央 **終端機 tab** 執行的 AI agent（Claude Code、Codex、**Antigravity**）可於拆解任務後，
  透過 `lmux new-tab` 在同一個 **workspace** 內以背景方式派出受管的 **Worker tab**，並以單向父子歸屬
  權限進行等待（`lmux wait`）、讀取畫面（`lmux read`）、送出輸入或控制鍵（`lmux send`），以及在確認
  取得結果與可還原的 session 資訊後安全關閉（`lmux close`）。同時於 **Pane Tab Strip** 與 **Tab 子列**
  呈現輕量圖示標記，並維持跨分頁隔離、不搶鍵盤焦點與密碼輸入保護。

  作為 在 lmux 中央終端機與 AI agent 協作的使用者
  我想要 讓主對話視情況在同一個 workspace 背景開啟 Worker tab 分工，完成並確認拿到結果與 session 資訊後自動關閉
  這樣我就能 在同一工作區集中監看多工進度、維持分頁整潔，並在需要時依 session 名稱或 ID 還原任何 worker 對話

  架構資料流:
  +------------------------+   lmux new-tab / read / send / close / wait   +------------------------+
  |  父 tab (終端機 tab)    | -------------------------------------------> |  Control Socket Server |
  |  持有 LMUX_PANE_NONCE  | <------------------------------------------- |  呼叫者識別 + 歸屬守衛  |
  +------------------------+        JSON / 純文字結果與 session 資訊        +-----------+------------+
                                                                                      |
                                                                                      v
                                                                           +------------------------+
                                                                           |  Worker tab (背景分頁) |
                                                                           |  同 workspace 單層歸屬  |
                                                                           |  可跑 AI Agent / Shell |
                                                                           +------------------------+

  關鍵設計原則:
  - **不包裝 Agent CLI**：Worker tab 本質上是標準終端機分頁，支援任意 AI agent CLI 或 shell 指令，並透過
    SKILL 與文件引導各 agent 使用互動模式與可還原的 session 命名。
  - **單層單向歸屬**：僅持有合法分頁憑證的父 tab 可對自己於同一 workspace 派出的 Worker tab 進行讀、寫與
    關閉；不需開啟全域跨分頁送字，Worker tab 本身受隔離限制不可反控或逃逸。
  - **防誤殺與不搶焦點**：背景開關 Worker tab 不重建前景視圖亦不搶走鍵盤焦點；關閉操作分層保護使用者正在
    檢視、釘選、失敗或前景程序仍活躍的分頁，僅放行已完成回合且前景仍為該已知互動式 agent 的 Worker tab 免強制關閉。

  背景:
    假設 目前的 **workspace** 已在中央開啟一個作為 **父 tab** 的 **終端機 tab**

  # --- 開啟、命名與 UI 標示 ---

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsCLI.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsE2E.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsCreate.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsFocus.swift
  場景: 父 tab 以背景方式開啟具指定目錄與標題的 Worker tab 且不搶走鍵盤焦點
    假設 使用者的鍵盤焦點位於 **父 tab** 或其搜尋列，且同格另有其他分頁處於顯示狀態
    當 **父 tab** 執行 `lmux new-tab --background --cwd <dir> --title <title> --cmd <cmd> --json`
    那麼 系統應於 **父 tab** 後方在背景建立一個 **Worker tab**，工作目錄為指定目錄、標題鎖定為清理後的指定標題
    而且 JSON 回應應包含 `workspace`、`pane`、`title`、`cwd` 與指向 **父 tab** 的 `spawnedBy`
    而且 使用者目前的顯示分頁與鍵盤焦點皆不應被改變
    而且 緊接在啟動指令後執行 `lmux wait` 不應在目標程式啟動前誤回 **閒置**

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsCLI.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsE2E.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsCreate.swift
  場景: 父 tab 未指定 cwd 時繼承父 tab 的工作目錄並透過 list 與 wait 查得歸屬資訊
    假設 **父 tab** 位於目錄 A，且同格目前顯示的另一個分頁位於目錄 B
    當 **父 tab** 執行 `lmux new-tab --background --title "review-auth"`
    那麼 新建立的 **Worker tab** 應繼承目錄 A 而非目錄 B
    而且 `lmux list --json` 在該 **Worker tab** 項目應包含 `spawnedBy`，在非 **Worker tab** 項目則省略 `spawnedBy`
    而且 `lmux wait --json` 應包含該分頁的 `title` 與 `spawnedBy`

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsUI.swift
  場景: Pane Tab Strip 與 Tab 子列為 Worker tab 顯示輕量圖示並在歸屬解除後回復一般終端機外觀
    假設 **父 tab** 在背景派出一個帶有標題的 **Worker tab**
    當 檢視該 **workspace** 的 **Pane Tab Strip** 與展開後的 **Tab 子列**
    那麼 該 **Worker tab** 應在保留原有狀態燈與標題完整性的前提下顯示輕量 worker 圖示，與一般 **終端機 tab** 及 **預覽 tab** 區分
    當 該 **Worker tab** 因 **父 tab** 關閉或跨 **workspace** 移動而解除歸屬
    那麼 **Pane Tab Strip** 與 **Tab 子列** 應立即回復為一般 **終端機 tab** 外觀，不殘留 worker 圖示

  @e2e @error-handling
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsCreate.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsCLI.swift
  場景: new-tab 拒絕無效目錄、不合法標題控制字元與超過單一父 tab 數量上限
    假設 **父 tab** 嘗試傳入不存在或非目錄的 `--cwd` 路徑
    當 **父 tab** 執行 `lmux new-tab --cwd <invalid>`
    那麼 系統應拒絕請求並回報明確錯誤
    當 **父 tab** 傳入含換行與控制字元的 `--title`
    那麼 系統應折疊空白、移除控制字元並截斷至 128 字元內後再套用
    當 單一 **父 tab** 在同一 **workspace** 已擁有 16 個存活的 **Worker tab** 時再次執行 `lmux new-tab`
    那麼 系統應拒絕建立並回報已達上限錯誤

  # --- 讀取輸出與送出輸入 ---

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsSend.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsCLI.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsE2E.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsRead.swift
  場景: 父 tab 讀取背景 Worker tab 的終端畫面並可送出後續輸入與控制鍵
    假設 **父 tab** 已在背景開啟一個處於隱藏狀態的 **Worker tab** 並產生超過 100 行輸出
    當 **父 tab** 執行 `lmux read --pane <worker>`（支援 `--lines`、`--viewport`、`--all` 與 `--json`）
    那麼 系統應回傳經過控制字元過濾的終端輸出（行數上限 10,000 行、大小上限 1 MiB UTF-8），並維持該 **Worker tab** 於背景隱藏且不搶焦點
    而且 `--json` 回應應包含 `pane`、`workspace`、`title`、`state`、`agent`、`session`、`running` 與 `text`
    當 **父 tab** 執行 `lmux send --pane <worker>` 送出後續指令或中斷控制鍵
    那麼 系統應將輸入送達該 **Worker tab**，不需開啟全域跨分頁送字設定

  @e2e @error-handling
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsSend.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsRead.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsCLI.swift
  場景: 密碼輸入狀態、預覽 tab 與不合法 read 參數應被拒絕
    假設 **Worker tab** 正處於密碼輸入（secure input）狀態
    當 **父 tab** 對該 **Worker tab** 執行 `lmux read` 或 `lmux send`
    那麼 系統應拒絕存取並回報密碼輸入保護錯誤
    當 呼叫端對 `lmux read` 傳入互斥旗標、未知讀取模式、非整數行數或外部呼叫省略 `--pane`
    那麼 系統應拒絕請求並回報明確參數錯誤
    當 呼叫端在未授權情況下嘗試存取 **預覽 tab** 或不存在的分頁 ID
    那麼 系統應在查詢分頁類型或存在性之前先拒絕未授權呼叫

  # --- 單層歸屬隔離與跨分頁權限 ---

  @e2e @error-handling
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsSend.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsE2E.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsCreate.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsAccess.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsClose.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsRead.swift
  場景: 無效驗證憑證與無憑證分頁內行程不可取得或行使 Worker tab 歸屬權限
    假設 外部輸入權限已開啟或關閉，呼叫端送出非空但無效的驗證憑證
    當 該呼叫端執行 `lmux new-tab`、`lmux read`、`lmux send` 或 `lmux close`
    那麼 系統應立即以無效憑證拒絕，絕不降級視為外部呼叫
    當 位於 **父 tab** 內但缺少驗證憑證的行程嘗試對 **Worker tab** 執行 `lmux read`、`lmux send` 或 `lmux close`
    那麼 系統應拒絕跨分頁與關閉操作，不授予 **Worker tab** 歸屬權限

  @e2e @error-handling
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsSend.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsE2E.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsCreate.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsAccess.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsClose.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsRead.swift
  場景: Worker tab 受單層隔離限制，不可反控父 tab、存取共享 Inspector 或逃逸建立新分頁與 workspace
    假設 **父 tab** 已派出一個 **Worker tab**，且全域跨分頁送字未開啟
    當 該 **Worker tab**（無論是否移除自身驗證憑證）嘗試對 **父 tab** 或其他兄弟分頁執行 `lmux send`、`lmux read` 或 `lmux close`
    那麼 系統應全部拒絕
    當 該 **Worker tab** 嘗試存取同 **workspace** 的 **Inspector 終端機**、執行 `lmux new-workspace`（含不帶指令）或執行 `lmux new-tab`
    那麼 系統應一律拒絕以維持單層隔離

  @e2e @edge-case
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsAccess.swift
  場景: 父 tab 關閉或任一方跨 workspace 移動時立即解除歸屬並釋放配額
    假設 **父 tab** 已於目前 **workspace** 派出一個 **Worker tab**
    當 **父 tab** 被關閉，或 **父 tab** 與 **Worker tab** 任一方被拖曳移動至另一個 **workspace**
    那麼 該 **Worker tab** 應立即解除歸屬並回復為一般 **終端機 tab**，不再受單層隔離限制
    而且 即使日後移回原 **workspace**，原本的父子歸屬也不應自動復活
    而且 **父 tab** 原本佔用的存活 **Worker tab** 配額應被釋放

  # --- 分層安全關閉與 Session 資訊回報 ---

  @e2e @happy-path
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsCLI.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsE2E.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsClose.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsFocus.swift
  場景: 已完成的互動式 Agent Worker tab 與已回到閒置 shell 的 Worker tab 可免強制安全關閉並回傳 session 資訊
    假設 **父 tab** 派出的背景 **Worker tab** 內互動式 AI agent 已進入 **完成** 狀態（前景仍為該 agent），且該分頁未顯示於前景亦未釘選
    當 **父 tab** 執行 `lmux close <worker> --json`
    那麼 系統應於關閉前擷取並回傳 `closed: true`、`pane`、`workspace`、`title`、`agent`、`session` 與 `state`
    而且 該背景 **Worker tab** 應被關閉且不改變使用者目前的顯示分頁與鍵盤焦點
    當 另一個背景 shell **Worker tab** 的前景指令已結束並回到 lmux 能辨識的閒置提示字元（zsh 或 fish）
    那麼 **父 tab** 執行 `lmux close <shell-worker>` 亦應免 `--force` 正常關閉

  @e2e @error-handling
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsClose.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsCLI.swift
  場景: close 的硬不變量即使指定 --force 亦不可繞過
    假設 **父 tab** 嘗試關閉自己、已 **釘選的 tab**、**預覽 tab**、正在執行倒帶操作的分頁，或 **workspace** 內最後一個分頁
    當 **父 tab** 執行 `lmux close`（包含省略目標或加上 `--force`）
    那麼 系統應一律拒絕且錯誤訊息不應建議使用 `--force`

  @e2e @error-handling
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsClose.swift
  # @covered-by: App/Sources/lmux-apptest/WorkerTabsCLI.swift
  場景: close 的軟守衛預設保護前景檢視中、未完成、失敗或執行中前景程式的 Worker tab
    假設 **Worker tab** 符合下列任一狀態：目前正顯示於分割格前景、處於 **進行中** 或 **等待回應**（含待確認問答）、剛進入 **閒置** 競態但前景程式仍在執行、已進入失敗狀態，或正在執行非 agent 的前景程式
    當 **父 tab** 執行不帶 `--force` 的 `lmux close <worker>`
    那麼 系統應拒絕關閉並於錯誤訊息說明原因與提示可使用 `--force`
    當 **父 tab** 明確加上 `--force` 重新執行 `lmux close <worker> --force`
    那麼 系統應允許關閉該 **Worker tab** 並回傳最終 metadata
