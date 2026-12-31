# lmux

lmux 是一款面向 Claude Code、Codex CLI 與 **Antigravity** 工作流的原生 macOS 多工終端機應用程式（基於 Swift／AppKit／libghostty）。

## Language

**workspace**:
代表一組獨立的工作區，內含多個分割視圖與分頁、工作目錄及關聯的執行紀錄。
_Avoid_: project, session group, space

**tab**:
位於中央分割格內的單一分頁（可能是 **終端機 tab** 或 **預覽 tab**），對應程式中的 `Pane`。
_Avoid_: window tab, pane session

**終端機 tab**:
位於中央分割格內、由 `libghostty` 驅動的終端機分頁。
_Avoid_: terminal pane, shell session

**OSC 7501 能力查詢**:
程式詢問 **終端機 tab** 是否支援 OSC 7501。

**OSC 7501 狀態回報**:
程式透過 OSC 7501 回報自身狀態，由 lmux 更新 **終端機 tab**。

**進行中**:
**終端機 tab** 的 agent 正在工作。

**完成**:
agent 已結束回合，結果待使用者查看。

**閒置**:
agent 沒有進行中的回合，也沒有待查看的結果。

**背景子 agent**:
Claude 以背景模式派出、主回合結束後仍在工作的子 agent。

**待確認指令**:
定義見 [GLOSSARY.md](../GLOSSARY.md)。這是 Claude Code 回覆中交給使用者執行的指令。

**預覽 tab**:
位於中央分割格內、以 `WKWebView` 渲染 **可預覽檔案** 的獨立分頁。
_Avoid_: preview window, inline preview

**focused tab**:
使用者目前正在操作、擁有鍵盤焦點的分頁（可能是 **終端機 tab** 或 **預覽 tab**）。
_Avoid_: current tab, active pane

**可預覽檔案**:
支援於內建預覽檢視的本機檔案類型（Markdown、HTML 或純文字檔案）。
_Avoid_: viewable doc, preview doc

**開啟選單**:
在 **終端機 tab** 內按住 `⌘` 點擊 **可預覽檔案** 路徑或連結時彈出的快速選單。
_Avoid_: context menu, link popup

**通知 bar**:
停靠於左側欄最底部的折疊式通知配件區，包含調整把手、摘要列與 **通知卡片** 清單。
_Avoid_: inbox footer, notification drawer

**通知卡片**:
顯示在 **通知 bar** 內的單則訊息卡片，對應來源分頁的任務名稱、**workspace** 與回覆摘要。
_Avoid_: toast, alert item

**右側 Inspector**:
停靠於視窗右側的可調寬面板（預設開啟），整合「即時預覽」、「文件」、「脈絡摘要」、「執行記錄」與「終端機」分頁，並在 **focused tab** 有未完成的 **問答工作階段** 時動態顯示 **待確認面板**。
_Avoid_: right sidebar, inspector drawer, preview panel

**Inspector 終端機**:
位於 **右側 Inspector**「終端機」分頁內、與目前 **workspace** 綁定的互動式獨立終端機；收合面板與切換分頁只改變顯示狀態，shell 可繼續執行，並可透過 `lmux inspector` 查詢狀態、開啟、讀取輸出與送出指令。
_Avoid_: sidebar terminal, right terminal, helper pane, inspector shell, 右側終端機

**問答工作階段**:
由 `lmux ask` 透過控制 socket 發起、綁定來源 **終端機 tab** 的一次結構化提問與回覆週期，會經歷待作答、已送出、已取消或來源遺失等狀態。
_Avoid_: ask request, prompt session, form instance

**待確認面板**:
在 **右側 Inspector** 動態出現的純原生 SwiftUI 問答分頁，於 **focused tab** 存在未完成 **問答工作階段** 時自動切入，提供題目詳述、本機檔案與 Diff 引用、**Session 上下文補充**、選項作答與自由輸入，完成或取消後自動隱藏並還原先前分頁。
_Avoid_: ask panel, question drawer, form tab

**Session 上下文補充**:
附在 **待確認面板** 的本機脈絡，包含來源 **終端機 tab** 的任務起點、近期輪次、關鍵工具與異動檔案。有有效快取且本機模型可用時，另顯示 **工作區脈絡總結** 和可展開的 **對話脈絡小塊**，涵蓋同一工作區的近期對話。
_Avoid_: context summary, auto intro, transcript digest

**底部狀態列**（原型稱 **視窗底部狀態列**）:
跨越整個視窗底部的系統列，即時顯示目前 **workspace** 的 **Agent 遙測**、Git 變更統計與 **右側 Inspector** 快捷控制。
_Avoid_: footer bar, status strip, telemetry bar

**底部玻璃膠囊**:
位於中央 **終端機 tab** 下方、**底部狀態列** 上方的置中三圖示懸浮控制列，依序提供 Claude Code 待確認指令交接、**右側 Inspector** 終端機切換與 Session 文件捷徑。
_Avoid_: floating bar, command pill, bottom dock

**Beat Handoff**:
Claude Code 回覆中的 `## Beat Handoff` 結構化交接摘要（可為一般 Markdown 標題或純文字圍欄），其中的 `next:` 欄位標示下一步 `/beat:` 斜線指令，供使用者於 **底部玻璃膠囊** 檢視並完整複製。
_Avoid_: handoff card, beat summary block

**Pane Tab Strip**:
位於中央每個分割格頂部的圓角分頁與分割操作列，管理該格內的所有 **終端機 tab** 與 **預覽 tab**。
_Avoid_: inline tab bar, pane header

**Agent 遙測**:
從 Claude Code / Codex 的 Hook 事件與對話紀錄檔（含 token、context window 與費用估算）即時萃取的模型名稱、Turn 計數、Context Window 用量、**子 agent** 活動、**用量週期**與工具呼叫串流資訊；**Antigravity** 不解析對話紀錄檔，僅由 Hook 事件（`SessionStart`、`PreInvocation`、`PreToolUse` / `PostToolUse`）衍生模型名稱、Turn 計數與工具呼叫串流。
_Avoid_: agent stats, token metrics

**用量週期**:
Agent 供應商的配額時間窗（例如 Claude Code 的 5 小時與每週、Codex 的每週），包含已用比例與重置倒數；到期尚未收到新回報時顯示「等待更新」，欄位缺失時顯示「無資料」。
_Avoid_: rate window, quota bucket

**配額群組**:
同一帳號下以來源識別碼（例如 Codex `limit_id`）區分的獨立配額額度分組；各 **終端機 tab** 僅顯示自身所屬群組的 **用量週期**，無法辨識群組時顯示「無資料」。
_Avoid_: limit group, plan tier

**子 agent**:
由主 agent 在同一父 session 內派發的獨立子工作，以父 session 加子 agent ID 辨識，追蹤各自的狀態、執行耗時與可明確歸屬的輸入／輸出 token。
_Avoid_: child worker, background task

**Antigravity**:
Google Antigravity CLI（`agy`）及其跨介面（CLI、IDE、Antigravity App）共用的全域生命週期 Hook 設定（`~/.gemini/config/hooks.json`）。
_Avoid_: agy agent, gemini cli

**等待回應**:
Agent 需要使用者操作（權限確認或提問）而暫停執行的狀態，在 UI 呈現琥珀色指示並觸發等待回應提醒。
_Avoid_: 待輸入, blocked, waiting input

**拖曳降級**:
在拖曳調整邊欄寬度、**通知 bar** 高度、窗格分割線或縮放視窗期間，暫時停用背景毛玻璃模糊混合以確保 60fps 流暢度的保護機制。
_Avoid_: blur-off, opaque fallback mode

**UI 原型**:
位於根目錄的單檔互動式 HTML 原型（`preview-mockup.html`），用來對照驗證雙主題液態玻璃外觀與工作台互動；原型裡的 **視窗底部狀態列** 即對應正式 App 的 **底部狀態列**。
_Avoid_: mockup HTML

**摘要列**:
**通知 bar** 最上方顯示鈴鐺與未讀數、支援點擊收合通知清單的固定列。
_Avoid_: notification header

**High-Key Crystal / Obsidian Midnight**:
lmux 雙主題 Apple Liquid Glass 視覺模式：淺色高透 **High-Key Crystal** 與深色沉穩 **Obsidian Midnight**。

**active-ring**:
目前擁有鍵盤焦點之中央分割格周圍顯示的 `1.5pt` 藍色聚焦邊框光環（與未讀待輸入的琥珀色光環區隔）。

**對話脈絡小塊**:
由本機 Apple Intelligence 針對單一對話中連續數輪增量萃取的 1–2 句純文字進度紀錄，附帶時間範圍與來源 **workspace** 路徑，存入本機索引資料庫且不重複壓縮。
_Avoid_: chunk digest, timeline snippet, rolling note

**工作區脈絡總結**:
由本機 Apple Intelligence 彙整同一 **workspace** 近期 **對話脈絡小塊**（可跨 `/clear` 新對話）而成的 2 句精簡總結（已完成事項＋最新停滯點），零延遲顯示於 **右側 Inspector** 的「脈絡摘要」分頁與 **待確認面板** 的 **Session 上下文補充** 最上方。
_Avoid_: pinned headline, overview summary, AI context

**標題列資訊膠囊**:
位於視窗統一標題列中央的玻璃膠囊元件，顯示目前選取 **workspace** 的狀態燈、名稱、Git 分支與工作目錄路徑，寬度依內容在左右標題列按鈕之間的可用空間內展開。
_Avoid_: top pill, header chip, center pill

**linked worktree**:
透過 `git worktree add` 建立的獨立工作目錄（其 `.git` 為指向主倉庫 `.git/worktrees/<name>` 的檔案，與一般主倉庫及 submodule 區隔）。
_Avoid_: worktree folder, git checkout dir

**雙層脫敏**:
`lmux` App 在本機先以確定性規則與環境資訊遮蔽 **Inspector 終端機** 的固定格式機敏值，再由 Apple Intelligence 補抓非結構化個資與帳密。模型不可用、逾時或必要分塊解析失敗時，只回傳第一層結果並標示原因。完整掃描表示必要步驟完成，仍可能漏判。
_Avoid_: AI redaction, PII filter, masking

**可辨識的內部主機**:
在 Inspector 讀取規格中，指符合主機名稱格式且以完整的 `.internal` 網域結尾的名稱，例如 `db.corp.internal`。大小寫不影響判斷。`db.internal.example.com` 不符合。其他內部名稱仍可能由語意模型辨識。
_Avoid_: 所有私有名稱、任意含 internal 的字串

**開發識別碼**:
由欄位用途及完整格式共同辨識的 Git 提交雜湊或請求 UUID。若同一次讀取中相同的值也明確用作憑證，所有副本均須遮蔽。僅格式相同但值不同的識別碼不受影響。
_Avoid_: 安全字串、UUID 白名單

## Relationships

- 每個 **workspace** 擁有一棵分割樹，每個葉節點（分割格）上方有一個 **Pane Tab Strip**，管理一個以上的 **終端機 tab** 或 **預覽 tab**
- 整個視窗同一時間只有一個 **focused tab**
- **底部狀態列** 與 **右側 Inspector** 的「脈絡摘要」、「執行記錄」會跟著目前選取的 **workspace** 與 **focused tab** 即時切換
- **可預覽檔案** 透過 **開啟選單** 可開啟在 **右側 Inspector** 的「即時預覽」，或開成獨立 **預覽 tab**

## Example dialogue

> **Developer:** "我在終端機按 ⌘ 點擊 `README.md`，應該開在 **預覽 tab** 還是 **右側 Inspector**？"
> **Product:** "預設從 **開啟選單** 的第一項開在 **右側 Inspector** 的「即時預覽」不打斷終端機版面；需要並排比較時，依然能選「在新 tab 預覽」開成 **預覽 tab**。"

## Flagged ambiguities

- 「預覽」過去僅指分割窗格內的 **預覽 tab**；擴充 **右側 Inspector** 後，兩者以名詞嚴格區分：「即時預覽」指 **右側 Inspector** 分頁，「**預覽 tab**」指中央分割格內的獨立分頁。
- 「狀態列／footer」與「通知 bar」容易混淆：位於左側欄下方的為 **通知 bar**，跨越整個視窗最底部的為 **底部狀態列**。
