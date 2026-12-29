---
change: inspector-terminal
date: 2026-11-30
sha: c69c878
mode: incremental
round: 8
base: 04b28e2
findings:
  - { id: F1, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Controller.swift:507", fix: "Include busy Inspector shells in quit and workspace-close confirmation and use consistent busy detection for direct Inspector close.", status: fixed }
  - { id: F2, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Controller.swift:975", fix: "Preserve the workspace and its live Inspector shell when the last central tab exits or is moved to another workspace.", status: fixed }
  - { id: F3, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/CmuxImport.swift:756", fix: "Treat a live Inspector shell as workspace use when deciding which workspaces import and undo can discard.", status: fixed }
  - { id: F4, severity: CRITICAL, dimension: 4, scenario: "", file: "Core/Tests/LmuxHooksTests/SocketEndToEndTests.swift:174", fix: "Make the latency test terminate cleanly on a delivery timeout and stabilize the event wait while preserving its latency budget.", status: fixed }
  - { id: F5, severity: WARNING, dimension: 2, scenario: "", file: "App/Sources/LmuxUI/InspectorTerminal.swift:16", fix: "Use the focused pane directory only for a terminal pane and cover the workspace fallback when a central preview has focus.", status: fixed, reach: reachable }
  - { id: F6, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Controller.swift:461", fix: "Preserve keyboard focus on the original visible Inspector shell when its close confirmation is canceled.", status: fixed, reach: reachable }
  - { id: F7, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Controller.swift:402", fix: "Synchronize Inspector surface focus and rendering with window activation, occlusion, and view attachment.", status: fixed, reach: reachable }
  - { id: F8, severity: WARNING, dimension: 1C, scenario: "收合後可點擊中央已印出的折行路徑並在右側預覽", file: "App/Sources/lmux-apptest/InspectorTerminalPreviewTests.swift:75", fix: "Capture the original Inspector surface before collapse and fail explicitly if that session disappears or is replaced.", status: fixed, reach: reachable }
  - { id: F9, severity: SUGGESTION, dimension: 5A, scenario: "", file: "GLOSSARY.md:121", fix: "Include the Terminal tab in the Right Inspector tab list in GLOSSARY.md and beat/CONTEXT.md.", status: fixed, reach: reachable }
  - { id: F10, severity: SUGGESTION, dimension: 5C, scenario: "", file: "App/README.md:3", fix: "Include the Terminal tab and its focus behavior in the App overview and module description.", status: fixed, reach: reachable }
  - { id: F11, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Controller.swift:1529", fix: "Keep Inspector undo bindings and menu actions from invoking Undo Send on a central session.", status: fixed }
  - { id: F12, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/SidebarSelection.swift:135", fix: "Consume the key that dismisses the workspace close card or explicitly deliver it to the restored Inspector responder.", status: fixed, reach: reachable }
  - { id: F13, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Controller.swift:1017", fix: "Preserve the Inspector session without repeatedly launching a finite configured command when the replacement central pane exits.", status: fixed, reach: reachable }
  - { id: F14, severity: WARNING, dimension: 2, scenario: "中央終端機未回報目錄時從 workspace 的工作目錄開始", file: "App/Sources/LmuxUI/InspectorTerminal.swift:16", fix: "Use a terminal-reported working directory before falling back to the workspace and test a central pane whose launch directory differs.", status: fixed, reach: reachable }
  - { id: F15, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/LiquidGlass.swift:339", fix: "Diagnose and fix the missed titlebar double-click so the mounted chip triggers Rename in the full App regression.", status: fixed }
  - { id: F16, severity: CRITICAL, dimension: 4, scenario: "", file: "App/scripts/apptest.sh:66", fix: "Trace and prevent the headless lmux-apptest window from entering a display, keeping the window watcher and full regression gate active.", status: fixed }
  - { id: F17, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/ZoomClearReorder.swift:290", fix: "Trace the extra idle CPU after a sidebar drag and restore the existing CPU budget check in the full App run.", status: fixed }
  - { id: F18, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/Agents.swift:142", fix: "Trace the post-exit OSC 7501 completion and ensure it produces exactly one notification and preserves the expected cleanup state.", status: fixed }
  - { id: F19, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/Agents.swift:256", fix: "Trace the OSC 7501 exit watch and make killed reporters return to idle and clear the header without waiting for a title change or polling.", status: fixed }
  - { id: F20, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/InspectorTerminalWindowTests.swift:26", fix: "Trace the mount and responder state when switching from Preview to an existing shell and ensure it takes keyboard focus without another window activation.", status: fixed }
  - { id: F21, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/InspectorTerminalInteractionTests.swift:221", fix: "Give the real shell enough uptime to take Ghostty's normal exit path and keep the cleanup and focus assertions.", status: fixed }
---

# inspector-terminal 第 8 輪驗證

本輪採增量驗證，範圍為 `04b28e2..c69c878`。兩位獨立審查者複查工作目錄、警示、輸入焦點、Escape、關閉與測試差異。六個情境文字未變更，其原有對照沿用前輪。完整本機 App 與 Core 測試使用固定快照 `55e8b63`。後續提交 `c69c878` 只修改 shell 退出測試，另以該版本重跑 Inspector 專項。

| 維度 | 結果 | 摘要 |
| --- | --- | --- |
| 1A Gherkin 品質 | 沿用 | 六個情境無變更。 |
| 1B 測試覆蓋 | 沿用 | 六個情境都保有對應的 App 測試。 |
| 1C 測試品質 | 通過 | 六個情境都有可執行的行為斷言，涵蓋 shell 輸出、工作目錄、焦點、版面與 session 身分。 |
| 2 提案對齊 | 通過 | 工作目錄優先順序、workspace shell 歸屬、收合與取回焦點、顯式關閉及預覽後接續原 shell 均有對應實作。 |
| 3 設計遵循 | 略過 | design 階段為 `skipped`。 |
| 4 程式品質與回歸 | 未通過 | 完整 App 測試發現 F20。Ghostty 關閉快捷鍵的存活程序確認、取消後恢復焦點及輸入路由已複查。 |
| 5 文件同步 | 通過 | F9、F10 的分頁與焦點說明已補齊。 |

## Findings

- **F20，Critical，待修。** 從 Preview 切到已存在的 Inspector shell 時，完整回歸的 window 組 18/19。測試在三秒內未同時觀察到 surface 可見與成為第一響應者。模擬視窗重新取得焦點後，Ghostty 焦點檢查通過。現有紀錄無法區分首次切換時是掛載未完成，還是第一響應者切換未完成。專項重跑 window 組 19/19。該提交只修改 lifecycle 測試，F20 所涉程式和測試未改。請在原路徑補齊掛載、待處理焦點與響應者的診斷，並重跑完整 App 套件。
- **F21，Critical，已修。** 完整回歸的 lifecycle 組 13/14，失敗的是 shell 退出後的清理及中央焦點。Ghostty 在 macOS 對啟動未滿 250 ms 就退出的程序採用另一條處理路徑，當時的測試可能過早送出 `exit`。`c69c878` 讓真實 shell 多執行一秒再退出，保留清理及焦點斷言。新版 lifecycle 專項通過 14/14。
- 依第 8 輪收斂規則，另兩項非 Critical 審查意見只計數。

## 自動化測試

- Feature lint 與 Beat 結構檢查均無錯誤。結構檢查提示同時有兩個 active changes。
- `55e8b63` 的完整本機 App 端對端與回歸套件退出碼為 1，47 組回報共 2,039/2,041 項通過。OSC 7501 群組最後一個成員退出與清理通過。視窗隔離、暫存目錄與 shell 歷史檢查均通過。
- `55e8b63` 的 Core 行為測試退出碼為 0，Swift Testing 243 項及 XCTest 7 項通過。`c69c878` 無 Core 修改。
- `c69c878` 的 `App/scripts/apptest.sh --inspector-terminal` 退出碼為 0，159/159 項通過。可見視窗的關閉對話框案例屬於 CI 專用的 `--real-window` 階段，本輪僅審查程式。

## 結果

第 8 輪有 1 項未解決的 Critical，0 項未解決的 Warning。

未解決項目從 0 增加到 1。下一次修正前，先對照最近的 `c69c878` 測試變更與 `6ab86c6` 的輸入路由變更，確認完整回歸觀察到的 Preview 切回失敗。修完本輪後，後續焦點與關閉行為變更宜拆成較小的變更驗證。

## F20 修正紀錄

回歸測試讓 surface 先掛載，再將 SwiftUI 容器接上視窗。修正前，surface 已可見且持有待處理的焦點請求，第一響應者仍留在中央。修正後，容器接上原視窗即排程同步，原 shell 取得鍵盤焦點。視窗組由 19/20 變成 20/20。

基於 `29f1910` 加上 F20 修正的固定快照，Inspector Terminal 專項通過 163/163，完整 App 回歸中的 F20 也通過。完整 App 套件退出碼為 1，共 2,038/2,045 項通過。其他失敗分別出現在 Rewind 移除、Preview 候選檔瀏覽歷史及 hooks 提示。本輪保留第 8 輪的驗證結果，並同步已解決後的 finding 計數。
