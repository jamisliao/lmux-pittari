# 雙軌檔案預覽設計

## Approach

⌘-click 終端機路徑時，`PreviewTarget` 驗證檔案與格式，再由 `OpenMenu` 顯示五個選項。右側 Inspector 的「即時預覽」及中央分割格的「在新 tab 預覽」共用 `PreviewView`。使用者也能從 Inspector 的檔案清單和 Git Diff 開啟預覽。

Markdown 與純文字透過 `lmux-preview` scheme 顯示。純文字以 UTF-8 解讀，無效位元組以替代字元顯示。頁面使用跳脫過的等寬 `<pre>`、長行換行、外觀配色與嚴格的內容安全政策。一般 HTML 經同目錄讀取授權載入，明確授權的根目錄預覽則走專用 scheme。

Inspector 由 `WorkspacePreviewCoordinator` 維護各工作區的選取檔案，切換工作區時隔離舊 WebView、導覽歷程與檔案監看。中央預覽 tab 維持獨立分頁行為。兩軌都在檔案變動時更新。

## Key Decisions

1. 雙軌預覽及五項開啟選單見 [ADR 0008](../../../docs/adr/0008-dual-track-inspector-preview.md)。第一個動作是「在右側欄即時預覽」，第二個是「在新 tab 預覽」。此決策取代純文字預覽提案中「選單項目不變」的約定。
2. 純文字依副檔名查 macOS UTType，排除 Markdown、HTML、RTF 和 SVG。符號連結兩端須符合相同格式。副檔名判定也讓監看能在原檔刪除後顯示缺檔狀態。
3. 純文字只允許整頁 scheme 回應，保留大小上限、檔案開啟錯誤與重新載入的處理。關閉 JavaScript，禁止以純文字作為圖片子資源，也不跟隨純文字頁內連結。等寬內容換行，保留兩指滑動導覽與更新時的捲動位置。
4. 工作區檔案切換、右側欄排版、Git Diff 和底欄導覽的整體決策見 [Liquid Glass 工作台設計](../liquid-glass/design.md)。

## Components

| 元件 | 責任 |
|---|---|
| `PreviewTarget.swift`、`OpenMenu.swift` | 路徑與格式驗證，以及開啟選單。 |
| `PreviewView.swift`、`PreviewViewNavigation.swift`、`PreviewWatcher.swift` | WebKit 載入與導覽、外部開啟與檔案監看。 |
| `PreviewScheme.swift`、`MarkdownHTML.swift` | Markdown、純文字及授權 HTML 的 scheme 回應與內容渲染。 |
| `WorkspacePreviewCoordinator.swift`、`InspectorPreviewPane.swift` | 隔離各工作區的即時預覽、導覽控制與檔案選取。 |
| `PreviewInteractions.swift`、`PreviewText.swift`、`preview-check.swift` 與 `preview-webkit-check*.swift` | 開啟選單、雙軌載入、純文字及 WebKit 行為驗證。 |

### 邊緣情況

| 情況 | 結果 |
|---|---|
| `a.txt` 是指向 `b.md` 的 symlink | 種類不同，顯示「檔案已不存在」（與現有 Markdown 的 symlink 規則相同） |
| 空檔案 | 顯示空白頁面 |
| `.sh` 有執行權限 | 只讀取內容，不執行 |
| 沒有副檔名（`Makefile`、`.env`） | `pathExtension` 是空字串，不查 UTType，不是純文字檔，照原本流程 |
| `.md` 是指向 `.html` 的 symlink | 改版前會跳出選單、預覽顯示「檔案已不存在」；改版後種類不同，照原本流程（`preview-check` 有檢查） |
| `.command`、`.tool` | 本機 UTType 是 `com.apple.terminal.shell-script`，屬於純文字，可以預覽；「用預設 app 開」被 `UntrustedURL` 的副檔名規則擋下（apptest 有檢查） |
| 內容含雙向控制字元或零寬字元（例如 U+202E） | 原樣交給 WebKit，畫面上可能重排或看不見。**待使用者決定**是否改成顯示可見標記（security review 提出） |
| tab 開著時，LaunchServices 的類型登記改變（例如新裝的 app 宣告了 `.conf`） | 監看重新判斷種類，可能改顯示「檔案已不存在」。執行中的 process 的 UTType 結果會不會即時改變：未查證 |
| 剛建立檔案就馬上開啟 | plan 階段的 WebKit 檢查偶發失敗過：推測監看收到建檔事件，在新頁面載入完成前重新載入了上一頁（未證實）。Markdown 也走同一段監看程式，不是這個 change 新增的。測試改成先建好檔案、等 0.5 秒再開 |
| `.log` 持續寫入 | 每次變動都重新載入；捲動位置不變，不跳回開頭（plan 階段在真的 WKWebView 實測：更新前後 `scrollY` 都是 9002） |

## History

- 2026-11-17 plain-text-preview，加入純文字原樣顯示。
- 2026-12-08 preview-liquid-glass，加入右側即時預覽並更新開啟選單。
