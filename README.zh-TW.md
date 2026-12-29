<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo-dark.svg">
    <img src="assets/logo.svg" alt="lmux-pittari" width="240">
  </picture>
</p>

<h3 align="center">lmux-pittari — light mux, just right.</h3>

<p align="center">
  專為整天使用 Claude Code、Codex 與 Antigravity (<code>agy</code>) 打造的輕量原生 macOS 三欄終端工作台。<br>
  保留 <strong>lmux</strong> 之名，向原作者 <a href="https://github.com/sooftware">@sooftware</a> 與 <a href="https://github.com/sooftware/lmux">sooftware/lmux</a> 致敬；<br>
  <em>pittari</em>（ぴったり，日文「剛剛好」）—— 在極致輕量的核心上，只留下日常多 Agent 開發真正需要的功能，不多也不少。
</p>

<p align="center">
  <a href="https://github.com/jamisliao/lmux-pittari/releases/latest/download/lmux-arm64.dmg">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="assets/download-macos-dark.svg">
      <img src="assets/download-macos.svg" alt="Download app for macOS" width="146" height="60">
    </picture>
  </a>
</p>

<p align="center">
  <a href="README.md">English</a> | 繁體中文 | <a href="README.ja.md">日本語</a> | <a href="README.ko.md">한국어</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-2E3440?logo=apple&logoColor=white" alt="macOS 14+">
  <img src="https://img.shields.io/badge/built%20on-libghostty-5E81AC" alt="built on libghostty">
  <a href="https://github.com/jamisliao/lmux-pittari/releases/latest"><img src="https://img.shields.io/github/v/release/jamisliao/lmux-pittari?label=release&color=88C0D0" alt="latest release"></a>
  <img src="https://img.shields.io/badge/license-MIT-A3BE8C" alt="MIT">
</p>

<p align="center">
  macOS 14+, Apple Silicon · Fork of <a href="https://github.com/sooftware/lmux">sooftware/lmux</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/pittari-hero-dark.png">
    <img src="assets/screenshots/pittari-hero-light.png" alt="lmux-pittari 三欄 Liquid Glass 工作台" width="100%">
  </picture>
</p>

---

## 為什麼做 lmux-pittari？

市面上許多終端機越做越重，塞進了內建瀏覽器、SSH 工作區與上百個設定項；但當你每天同時開著好幾個 AI Agent 工作時，真正需要的其實很明確：

- **低耗電、不卡頓**，開十幾個工作區也能安靜待命。
- **一眼看懂每個 Agent 的狀態、子 Agent 進度與配額重置倒數**，不用來回切換或外掛一堆腳本。
- **順手檢視 Agent 寫出的文件與 Git Diff**，需要副終端機時隨開隨收、不擠壓中央寬度。
- **把指令交接與檔案開啟做得安全又順手**，同時絕不干擾你在外部終端機跑的工具。

[sooftware/lmux](https://github.com/sooftware/lmux) 已經打下了非常漂亮的原生 Swift + libghostty 輕量基礎。本專案刻意保留 **lmux** 的名稱（以及 `lmux.app` / `lmux` CLI）以向原作者 [@sooftware](https://github.com/sooftware) 致敬；加上 **pittari（ぴったり）**，代表在守住輕量原則的前提下，補齊日常多 Agent 開發的關鍵體驗——一切剛剛好。

---

## lmux-pittari 的核心亮點

### 1. 右側 Inspector 側邊欄（`⌥⌘B` 隨時開合）

把檢視、預覽、提問與伴隨終端機整合在右側面板；需要時展開，不需要時一鍵收合，立刻把完整寬度還給中央終端機：

- **Inspector 終端機（Sidebar Terminal）**<br>
  每個 workspace 都可在右側開啟一個獨立的伴隨終端機（預設從中央終端機的工作目錄啟動）。比起左右分割導致中央長路徑折行，收合右側欄後中央立刻恢復寬度，重新展開即可無縫接續原本的 shell 與收合期間的輸出；關閉時若偵測到前景仍有執行中的任務，會跳出確認避免誤關。

- **雙軌檔案即時預覽（Markdown / Mermaid / HTML / 純文字）**<br>
  在終端機中對可預覽的檔案路徑（支援相對路徑、`:行號` 如 `docs/design.md:12` 與 OSC 8 連結）按 `⌘`-click，會在游標旁跳出開啟選單：第一列先顯示完整路徑確認目標，接著可選擇 **在右側欄即時預覽**、**在新 tab 預覽**、**用預設 app 開**、**在 Finder 顯示** 或 **複製路徑**。
  - **Markdown**：完整支援標題、表格、清單、引用、Callout 提示框（`> [!NOTE]` 等）、相對路徑圖片與 **離線 Mermaid 圖表渲染**；即時跟隨 App／系統深淺色切換，內嵌 HTML 標籤僅原樣顯示不執行。
  - **HTML**：載入同資料夾 CSS、圖片與外部 CDN 腳本，適合檢視 Agent 產出的報告或原型頁；不保留 cookie 與瀏覽器儲存區，關閉即清。
  - **純文字檔**：支援 `.txt`、`.sh`、`.yaml`、`.json`、`.log`、`.py` 等 macOS 判定為純文字的檔案，等寬原樣顯示、自動換行，且絕不執行（即使是有執行權限的 shell script 也只讀不跑）。
  - **即時重載（Live Reload）**：直接監看檔案所在資料夾（相容「寫暫存檔再改名」的原子存檔），Agent 邊改文件、預覽就即時刷新並保留捲動位置；採 opt-in 設計，平常不載入 `WKWebView`。

- **Session 文件（Session Documents）**<br>
  自動彙整當前 session 相關文件，點一下直接切換進即時預覽。

- **工作區脈絡摘要（Context Summary）**<br>
  以本機 Apple Intelligence 增量整理對話脈絡小塊，並彙整跨 `/clear` 的工作區脈絡總結；背景非同步 Git 狀態同步在底部狀態列顯示分支與行數增減。

- **執行記錄與用量監控（Activity & Telemetry）**<br>
  即時呈現本次 session 的 Tool Call 串流、背景子 Agent 的狀態／耗時／Token 用量、Prompt Cache 命中與估算成本，以及配額用量明細。

- **待確認詢問面板與受控 Agent CLI（`lmux ask`、`lmux inspector`、Worker Tab）**<br>
  由 `lmux ask` 驅動的原生 SwiftUI 待確認互動面板（支援零 Token 本地脈絡與 Diff 引用）；另提供 workspace 範圍的 `lmux inspector` 控制，以及單層背景 **Worker Tab**（`lmux new-tab --background`、`wait`、`read`、`send`、`close`），遇密碼輸入自動拒絕讀寫。

<p align="center">
  <img src="assets/screenshots/pittari-inspector-dark.png" alt="lmux-pittari 右側 Inspector 執行記錄、配額與遙測面板" width="100%">
</p>

---

### 2. 底部玻璃膠囊快速鍵與原生 Agent HUD 狀態列

- **底部 Agent HUD 膠囊狀態列（原生支援 Claude Code & Codex 用量與重置倒數）**<br>
  以分組玻璃膠囊在視窗底部呈現目前終端機分頁的 **執行狀態、耗時、模型名稱、進行中子 Agent 數、Context Window 用量與 Git 分支摘要**，並原生整合官方用量與重置資訊：
  - **Claude Code**：透過透明 Status Line Bridge 直接讀取官方遙測資料（完整保留你既有的 Claude HUD／status line 設定與輸出），即時顯示 **官方 Context 用量、5 小時與每週（7 天）配額使用比例，以及即時重置倒數**；配額到期時自動顯示「等待更新」，收到下一次有效回報即刻刷新。
  - **Codex**：原生讀取本機 rollout 與帳號限額資料，即時顯示 **每週配額使用比例與重置倒數**，並依配額群組精準歸屬。
  - **事件驅動、零輪詢**：只在事件抵達時更新資料，倒數與耗時僅由畫面時鐘計算，不額外啟動背景程序、不反覆讀檔、不發起網路請求；視窗變窄時自動依優先順序收起次要欄位，保留最關鍵的狀態、模型與配額倒數。
  - 點擊狀態列任一指標即可直接展開並跳轉至右側 Inspector 對應分頁。

- **Session Command Dock（中央終端機下方置中三圖示玻璃膠囊）**<br>
  - **待確認指令交接**：自動解析 Claude Code 回覆中的交接指令（`lmux-command` 區塊與 `## Beat Handoff` `next:`）。單筆可貼入指令點一下直接貼入空白 shell 草稿（不自動執行）；多筆時展開卡片清單直接逐筆貼入或複製。
  - **Inspector 終端機捷徑**：一鍵切換右側 Inspector 的終端機分頁，保留原本的 workspace shell。
  - **Session 文件捷徑**：一鍵開啟右側 Inspector 的文件分頁檢視並進入即時預覽。

<p align="center">
  <img src="assets/screenshots/pittari-hud-dock-dark.png" alt="lmux-pittari 底部 Agent HUD 狀態列與指令交接彈窗" width="100%">
</p>

---

### 3. Apple Liquid Glass 三欄工作台與左側側邊欄

- **雙主題 Apple Liquid Glass 設計系統**<br>
  內建淺色 **High-Key Crystal** 與深色 **Obsidian Midnight** 兩套玻璃主題，搭配置中 Titlebar 資訊膠囊（狀態燈、名稱、Git 分支與目錄路徑）。拖曳縮放各面板時自動進入「拖曳降級」保持流暢，並完整支援 macOS「減少透明度」與「減少動態效果」。

- **側邊欄分頁樹（Sidebar Tab Tree）**<br>
  Workspace 採圓角玻璃卡片呈現，支援狀態篩選與展開箭頭——展開即可一次看到底下每個分頁的類型（終端機／預覽）、標題與各自的 Agent 狀態，點擊即可切換或直接關閉，拖曳重排 workspace 時也會同步移動。

- **側邊欄底部通知列（Notification Bar）**<br>
  底部常駐可上下拖曳調整高度的通知列，以玻璃卡片列出近期通知（任務名稱、workspace 與訊息摘要），並自動反白目前聚焦分頁的最新通知。

---

### 4. 一等公民多 Agent 支援（Claude Code / Codex / Antigravity）

- **新增 Antigravity (`agy` CLI) 完整整合**<br>
  與 Claude Code、Codex 同享完整的生命週期 Hook、側邊欄與底部狀態追蹤、待輸入通知與重啟對話恢復（`agy --resume`），並完整相容 `~/.gemini/config/hooks.json` 中你既有的其他自訂 hooks。

- **更準確的 Agent 狀態追蹤**<br>
  訂閱 Claude Code 壓縮事件——執行 `/compact` 時側邊欄顯示 `Compacting`，結束後恢復原狀態；當背景子 Agent 仍在運作時，分頁維持進行中，不會提早誤判完成。

- **分頁範圍的 Hooks（Session-scoped Hooks）**<br>
  將 hooks 限縮在 `lmux-pittari` 終端機分頁內觸發，絕不干擾你在外部終端機或 IDE 執行的 Agent，並支援將舊版全域 hooks 自動遷移過來。

---

## 承襲自 lmux 的核心體驗

- **原生輕量**：Native Swift + libghostty，無 Electron；視窗隱藏、最小化或被遮擋時停止繪製並釋放 GPU 負擔，CI 嚴格控管閒置與忙碌時的 CPU 預算。
- **重開、更新、重啟都不丟現場**：自動還原所有 workspace、分割窗格、目錄，並接續原本的 Claude Code、Codex 與 Antigravity session。誤關了上週的工作區？按 `⇧⌘H` 開啟 History 就能找回來。
- **絕不包裝 CLI**：只透過 hooks 與 OSC 7501 監聽狀態，不改動 `claude`、`codex` 或 `agy` 本身行為；按 `⇧⌘J` 立即跳到等待你回應的 Agent。
- **撤回送錯窗格的 Prompt（Claude Code）**：滑鼠懸停該輪對話按 `×` 即可回溯、按 `✎` 收回修改重送，剛送出時也能按 `⌘Z` 快速復原，不需重開 session。
- **無痛從 cmux 搬家**：一鍵匯入 cmux 的主題、字體、快捷鍵與開啟中的工作區（支援 Undo Import 完整還原）。
- **完善的中日韓輸入法（IME）體驗**：繁體中文（注音等）、簡體中文（拼音）、日文與韓文組字游標皆正確顯示、寬字元對齊、方向鍵交由輸入法處理，且 `⌃C` 依然正常中斷指令。

更多細節請參閱 **[完整功能清單](docs/features.md)**。

---

## 安裝

### 直接下載（macOS 14+，Apple Silicon）

前往 [GitHub Releases](https://github.com/jamisliao/lmux-pittari/releases) 下載最新的 `lmux-arm64.dmg`（或 `.zip`），開啟後將 `lmux.app` 拖進 `Applications` 資料夾即可。

### 從原始碼編譯

請參閱 [App/README.md](App/README.md)。

---

## 日常使用與快捷鍵

首次啟動時，若偵測到 cmux 設定會詢問是否一鍵匯入；接著依序詢問是否安裝 Claude Code、Codex 與 Antigravity hooks，並在修改設定檔前顯示完整 diff。

所有預設快捷鍵皆可在 Ghostty 設定檔中透過 `keybind` 覆寫：

| 操作 | 快捷鍵 / 方式 |
|---|---|
| 新增 workspace | `⌘N` |
| 向右 / 向下分割窗格 | `⌘D` / `⇧⌘D` |
| 關閉分頁 / 關閉 workspace | `⌘W` / `⇧⌘W`，或懸停側邊欄按 `×` |
| 在窗格內新增分頁 | `⌘T` |
| 切換分頁 | `⇧⌘[` / `⇧⌘]`、`⌃1`–`⌃8`、`⌃9`（最後一個） |
| 切換 workspace | `⌘1`–`⌘8`、`⌘9`（最後一個）、`⌃⌘[` / `⌃⌘]` |
| 展開 workspace 查看分頁樹 | 點擊側邊欄列上的展開箭頭 |
| 拖曳排序 workspace | 拖曳側邊欄列 |
| 在窗格間切換焦點 | `⌘[` / `⌘]` |
| 放大目前窗格（暫時隱藏其餘窗格） | `⇧⌘↩` |
| 顯示 / 隱藏左側側邊欄 | `⌘B` 或 `⌃⌘S` |
| 顯示 / 隱藏右側 Inspector | `⌥⌘B` |
| 預覽終端機裡的檔案（`.md` / `.html` / 純文字） | `⌘`-click 檔案路徑，選擇右側欄預覽或新分頁預覽 |
| 開啟下方玻璃膠囊（指令交接 / Inspector 終端機 / Session 文件） | 點擊中央終端機下方三圖示玻璃膠囊 |
| 跳至需要你處理的 Agent | `⇧⌘J` |
| 查看未讀 / 近期通知 | `⇧⌘U`、點擊鈴鐺，或拉高側邊欄底部通知列 |
| 手動清除狀態 | 在側邊欄列上按右鍵 → **Clear Status** |
| 搜尋歷史 session（History） | `⇧⌘H` |
| 複製 / 編輯重送 / 撤回單輪對話 | 懸停該輪對話，點 `⧉` / `✎` / `×` |
| 以 Markdown 複製最後一則回覆 | `⌥⌘C` |
| 復原剛送出的 prompt | 提示條顯示期間按 `⌘Z` |
| 搜尋捲動緩衝區 | `⌘F` |
| 開啟設定（主題、字體、Hooks 等） | `⌘,` |

---

## 效能實測

於 Apple M2 Pro（macOS 27.3.1）以 `lmux-pittari` Release 版（`521-8735eea`，arm64）依 [scripts/BENCH.md](scripts/BENCH.md) 標準量測：**10 workspaces × 2 panes = 20 個存活閒置 shell**，靜置 15 秒後取樣 60 秒，每組獨立重新啟動 3 輪取中位數（`scripts/bench.sh --workspaces 10 --reps 3`）。

| 指標 | 前景執行 | 背景待機（`LMUX_HEADLESS_BACKGROUND=1`） |
|---|---:|---:|
| App 體積 | 35.0 MB | 35.0 MB |
| 窗格數 / 存活 Shell | 20 / 20 | 20 / 20 |
| 實體記憶體占用（中位數，min–max） | **97 MB** (97–98 MB) | **79 MB** (79–80 MB) |
| 60 秒平均閒置 CPU（中位數，min–max） | **0.16%** (0.09–0.25%) | **0.11%** (0.07–0.28%) |
| 啟動時間（中位數） | **0.56 s** | **0.58 s** |

未開啟預覽前不載入 `WKWebView`（`xpc_webkit = 0 MB`），視窗退到背景時自動釋放 GPU 記憶體（97 MB → 79 MB）。子 shell 程序依 [scripts/BENCH.md](scripts/BENCH.md) 規則不計入 App 總量。

---

## 開發原則與貢獻

每一項改動都會依以下原則檢視：

- **輕量優先**：只增加重量、很少用到的功能會被捨棄；CI 會攔截任何讓閒置 CPU 超標的變更。
- **絕不包裝 Agent CLI**：僅透過 hooks、status line bridge 與 Agent 本身寫出的檔案運作，不改動 `claude`、`codex` 或 `agy` 的行為。
- **克制的介面**：每個事件只發一次通知，除非真的需要你介入，否則畫面保持安靜不閃爍。

歡迎各種修正與改進，編譯與測試說明請見 [CONTRIBUTING.md](CONTRIBUTING.md)；若要提案新功能，請先開 issue 討論。

---

## 常見問題（FAQ）

**這是 cmux 的 fork 嗎？**  
不是。`lmux-pittari` 是 [sooftware/lmux](https://github.com/sooftware/lmux) 的 fork，底層為原生 Swift + libghostty，不包含任何 cmux 程式碼。

**為什麼不直接用 Ghostty + tmux？**  
Ghostty + tmux 是很棒的組合，但沒有能顯示每個 Agent 狀態與分頁樹的側邊欄、右側 Inspector（伴隨終端機、即時預覽、Git Diff、用量監控與待確認面板）、底部原生用量與重置倒數 HUD、撤回誤送 prompt，以及重開自動接續 Agent session 的體驗。

**支援哪些 AI Agent？其他 CLI 可以用嗎？**  
一等公民支援 **Claude Code**、**Codex** 與 **Antigravity (`agy`)**。任何其他 CLI 只要印出 OSC 7501 跳脫序列（`printf '\e]7501;state=blocked:app=my-agent\e\\'`，詳見 [docs/agents.md](docs/agents.md#any-agent-osc-7501)）就能接入狀態與通知。

**支援 Linux 或 Windows 嗎？**  
不支援。本專案基於 macOS 原生 AppKit / SwiftUI 與 libghostty 開發。

**會回傳任何遙測或連網資料嗎？**  
不會。`lmux-pittari` 本體不發起任何網路請求（沒有遙測、沒有當機回報），底部狀態列的用量與重置資訊皆來自本機事件與官方輸出。只有在你主動開啟 `.md` 或 `.html` 預覽時，macOS `WKWebView` 才會載入該檔案本身引用的遠端圖片或腳本。完整磁碟寫入路徑與移除方式請見 [docs/features.md](docs/features.md#what-does-lmux-write-to-disk-and-how-do-i-remove-it)。

---

## 致謝

- [sooftware/lmux](https://github.com/sooftware/lmux)（[@sooftware](https://github.com/sooftware)）—— 本專案的源頭與設計基礎，保留 `lmux` 之名亦是為了向原作者致敬
- [Ghostty](https://github.com/ghostty-org/ghostty) 與 libghostty —— 強大的終端機渲染核心
- [cmux](https://github.com/manaflow-ai/cmux) —— 介面與工作流的靈感來源

<p align="center">
  如果 lmux-pittari 曾幫你救回一個送錯窗格的 prompt，或是讓多 Agent 開發變得更順手，歡迎點一顆 Star 支持。<br><br>
  <a href="https://github.com/jamisliao/lmux-pittari"><img src="https://img.shields.io/github/stars/jamisliao/lmux-pittari?style=social" alt="Star lmux-pittari on GitHub"></a>
</p>

<sub>MIT. Not affiliated with cmux, Ghostty, Anthropic, OpenAI, or Google; their names are used only to describe what lmux-pittari works with. Third-party licenses are in <a href="App/THIRD_PARTY_NOTICES.md">THIRD_PARTY_NOTICES</a>, also shipped inside lmux.app.</sub>
