---
change: ask-context-ai-digest
date: 2026-12-10
sha: db6a171
mode: incremental
round: 6
base: ac34f86
findings:
  - { id: F1, severity: CRITICAL, dimension: 3, scenario: "", file: "App/Sources/LmuxUI/WorkspaceDigestCoordinator.swift:142", fix: "在每次推論前重新確認 App 是否仍在前景，並測試小塊推論暫停期間切到背景的路徑。", status: fixed }
  - { id: F2, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/WorkspaceDigestRuntime.swift:172", fix: "獨立檢查 Inspector 已顯示快照的到期時間，並測試替代讀取等待期間的到期行為。", status: fixed }
  - { id: F3, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/AskContextBuilder.swift:88", fix: "發布 Ask 原始脈絡前驗證讀取時的 transcript 版本，並測試非同步處理期間的原地改寫。", status: fixed }
  - { id: F4, severity: CRITICAL, dimension: 4, scenario: "", file: "Core/Sources/LmuxSessions/WorkspaceDigestInvalidation.swift:127", fix: "解除 rewind 抑制後，Ask 標題和工具參數須確認來自有效分支，並測試保留舊文字的 append-only 分支切換。", status: fixed }
  - { id: F5, severity: WARNING, dimension: 1B, scenario: "開啟待確認面板時零延遲顯示工作區脈絡總結與可展開時間軸", file: "App/Sources/lmux-apptest/WorkspaceDigestRuntimeTests.swift:176", fix: "從 CLI 開啟實際掛載的 Ask，驗證總結畫面、預設收合、點擊展開，以及不可用與僅有小塊時的降級。", status: fixed, reach: reachable }
  - { id: F6, severity: WARNING, dimension: 1B, scenario: "本機模型不可用、逾時或輸出異常時背景整理安全跳過寫入", file: "App/Sources/lmux-apptest/WorkspaceDigestCoordinatorTests.swift:137", fix: "透過協調器執行模型不可用及逾時路徑並檢查持久化小塊和總結維持完整。", status: fixed, reach: reachable }
  - { id: F7, severity: WARNING, dimension: 1B, scenario: "Git Diff 服務讀取工作區變更統計與檔案 hunks，非 Git 目錄呈現空狀態", file: "App/Sources/lmux-apptest/LiquidGlassTelemetryTests.swift:1450", fix: "由具有 Git 與 agent 資料的工作區切到空工作區，驗證掛載中的 Trace 與狀態列清除上一個工作區的值。", status: fixed, reach: reachable }
  - { id: F8, severity: WARNING, dimension: 2, scenario: "", file: "beat/changes/ask-context-ai-digest/proposal.md:18", fix: "釐清推論逾時時有效快取應如何顯示，並同步提案、情境、設計與回歸測試。", status: fixed, reach: reachable }
  - { id: F9, severity: WARNING, dimension: 5A, scenario: "", file: "GLOSSARY.md:160", fix: "更新 Inspector 分頁清單並補齊變更引用的摘要及 Ask 詞彙。", status: fixed, reach: reachable }
  - { id: F10, severity: WARNING, dimension: 5A, scenario: "", file: "beat/CONTEXT.md:55", fix: "在 Session 上下文補充的定義加入可選的工作區快取總結和時間軸。", status: fixed, reach: reachable }
  - { id: F11, severity: WARNING, dimension: 5B, scenario: "", file: "docs/adr/0006-workspace-scoped-local-digest.md:3", fix: "將 ADR-0006 的 App 快取橋接類型更新為 HistoryModel。", status: fixed, reach: reachable }
  - { id: F12, severity: WARNING, dimension: 4, scenario: "", file: "Core/Sources/LmuxSessions/SessionIndex.swift:897", fix: "即使主 transcript 已進垃圾桶，也保留可重試清理 sidecar 和封存檔的狀態。", status: fixed, reach: reachable }
  - { id: F13, severity: WARNING, dimension: 4, scenario: "", file: "Core/Sources/LmuxSessions/WorkspaceDigestQueries.swift:13", fix: "用索引限制近期輸入候選並量測大型歷史資料集，避免每輪掃描完整 FTS corpus。", status: fixed, reach: reachable }
  - { id: F14, severity: SUGGESTION, dimension: 1A, scenario: "", file: "beat/changes/ask-context-ai-digest/features/ask-context-ai-digest.feature:30", fix: "讓共同背景適用於兩層測試，將 App 與終端機前提放在使用 UI 的情境。", status: open, reach: reachable }
  - { id: F15, severity: SUGGESTION, dimension: 1A, scenario: "Git Diff 服務讀取工作區變更統計與檔案 hunks，非 Git 目錄呈現空狀態", file: "beat/changes/ask-context-ai-digest/features/liquid-glass-app.feature:153", fix: "將 Git 服務合約與掛載中的 Trace 和狀態列空狀態拆成不同情境。", status: open, reach: reachable }
  - { id: F16, severity: SUGGESTION, dimension: 5C, scenario: "", file: "Core/Sources/LmuxSessions/WorkspaceDigestQueries.swift:4", fix: "在 LmuxSessions 模組 README 補充摘要查詢和來源失效 API。", status: open, reach: reachable }
  - { id: F17, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/GpuIdle.swift:529", fix: "釐清六輪工作區開關時的記憶體階躍，並讓完整 App 套件穩定通過既有門檻。", status: fixed }
  - { id: F18, severity: WARNING, dimension: 1B, scenario: "脈絡摘要分頁在模型不可用或尚無快取時顯示清楚狀態提示", file: "beat/changes/ask-context-ai-digest/features/ask-context-ai-digest.feature:85", fix: "讓摘要情境與 Liquid Glass 資料契約都明訂 Inspector 在沒有有效快取內容時才顯示狀態提示。", status: fixed, reach: reachable }
  - { id: F19, severity: WARNING, dimension: 4, scenario: "", file: "Core/Sources/LmuxSessions/WorkspaceDigestQueries.swift:70", fix: "將舊版索引補建成本限制於受影響的來源，並以含有大量無關歷史的資料集驗證補建成本。", status: fixed, reach: reachable }
  - { id: F20, severity: WARNING, dimension: 5C, scenario: "", file: "App/README.md:62", fix: "將 LmuxUI 模組表中的 InspectorDiffView 改為實際提供的 InspectorDigestView。", status: fixed, reach: reachable }
  - { id: F21, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/History.swift:466", fix: "讓 History 能從持久化的待完成刪除重新開啟重試，包含使用者關閉提示或重啟後。", status: fixed, reach: reachable }
  - { id: F22, severity: CRITICAL, dimension: 4, scenario: "", file: "App/scripts/preview-check.swift:353", fix: "釐清完整 App 套件下 Markdown 標題效能取樣的波動，保留既有 6 倍門檻並確認完整套件能通過。", status: fixed }
  - { id: F23, severity: CRITICAL, dimension: 4, scenario: "", file: "Core/Sources/LmuxSessions/SessionIndex.swift:918", fix: "已有 History 紀錄時，即使 transcript 缺失且有較早的待處理項目，也應完整刪除索引與封存並提交來源失效通知，並新增回歸測試。", status: fixed }
  - { id: F24, severity: CRITICAL, dimension: 4, scenario: "", file: "Core/Sources/LmuxSessions/SessionIndex.swift:952", fix: "完整刪除目前的 History 紀錄時，保留不同路徑的既有待清理項目，依路徑更新這次觀察到的檔案識別，並測試跨專案目錄還原後再次缺檔的案例。", status: fixed }
  - { id: F25, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/SessionCommandDockLayoutTests.swift:335", fix: "釐清主機深色外觀下亮色 canvas 顏色或 paneGap 斷言失敗的原因，保留兩項行為檢查並在兩種主機外觀驗證。", status: fixed }
  - { id: F26, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/SessionCommandDockLayoutTests.swift:428", fix: "釐清主機深色外觀下亮色標題列與選取色的解析，讓測試在明確的亮色外觀驗證既有門檻。", status: fixed }
  - { id: F27, severity: CRITICAL, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/NewUser.swift:591", fix: "釐清 Ghostty 主題切換後 hook 遷移讀取的 shell 命令，確認亮色與深色各自定位預期的啟動檔。", status: fixed }
---

# ask-context-ai-digest 驗證報告

第六輪採增量驗證，範圍為 `ac34f86..db6a171`。兩位獨立審查者複核摘要與 Ask 的快取顯示、來源失效、History 讀取和重試、舊版索引寫入、rewind，以及既有發現。Liquid Glass 四個修改情境已和原始備份比對。無關的主題、拖曳、失焦及遙測情境沿用上次獨立審查結果，完整自動測試涵蓋全套。

| 檢查面向 | 結果 |
| --- | --- |
| 情境品質、覆蓋與斷言 | 相關情境有可執行的 Swift 測試。F14、F15 維持開放建議。 |
| 提案與設計 | 有效快取會優先顯示。摘要來源失效後，重新開啟面板會隱藏舊內容。Rewind 清除最後一個標記後，既有 Ask 恢復有效分支。 |
| 程式碼品質 | 已修正項目維持原狀。四項本輪建議依收斂規則保留於報告正文，其中三項屬於程式碼品質。 |
| 長期文件 | F16 維持開放建議。設計文件仍描述原本的 History 讀取佇列。 |
| 行為與端對端回歸 | 完整 Core 與完整原生 App 套件通過。 |

## 既有發現與關聯覆蓋

- **F1–F13、F17–F27** 維持已修正。重驗重點包含推論前檢查前景狀態、替代讀取阻塞中的摘要到期、發布前的 transcript 版本檢查，以及 Trash 保留個別待處理路徑並可重試。未變更的 GPU、Dock、Markdown 與 hook 遷移修正由完整套件驗證。
- 來源移動且 History 暫停期間，重開摘要與切回既有 Ask 會隱藏舊摘要。排隊 Ask 啟用和正常追加後重試也有回歸覆蓋。參見 `App/Sources/lmux-apptest/WorkspaceDigestRuntimeTests.swift:155`。
- 成功 rewind 後，既有 Ask 會恢復有效分支的回合，並略過缺乏分支身分的標題與工具參數。Core 測試確認兩個標記解除後只寫入一次恢復事件。參見 `App/Sources/lmux-apptest/WorkspaceDigestAskTests.swift:91` 及 `Core/Tests/LmuxSessionsTests/WorkspaceDigestTests.swift:518`。
- **F14–F16** 維持開放建議，包含 Gherkin 前提與行為分層，以及 LmuxSessions README。

## 本輪觀察

第六輪只登錄新 CRITICAL 與既有項目的複核。三項程式碼品質警告和一項規格文件警告留在本段。

- 逐一驗證已索引 transcript 全前綴時，普通追加可能延長 SQLite 寫入鎖持有時間。參見 `Core/Sources/LmuxSessions/SessionIndex.swift:365`。
- 舊版寫入程序只修改資料庫可見性時，預先載入的摘要可能要等 History 重新整理才更新，即使 transcript 檔案本身未變。參見 `App/Sources/LmuxUI/WorkspaceDigestRuntime.swift:168`。
- 直接呼叫 Core 的 `purgeCopies` 時，並行 WAL reader 可能使 checkpoint 回報 busy 而留下舊頁。獨立審查以暫存 SQLite 資料庫重現。現有 App 與 CLI 入口未呼叫該 API。參見 `Core/Sources/LmuxSessions/SessionIndex.swift:962`。
- 設計仍描述摘要快取讀取經 History 寫入佇列，現行實作初始化後使用獨立 WAL 唯讀佇列。參見 `beat/changes/ask-context-ai-digest/design.md:83`。

## 自動測試與 lint

- 行為測試 `scripts/test-local.sh --core-only` 退出 0。Core 的 Swift 測試與 hook 延遲檢查皆通過。
- 端對端測試 `App/scripts/apptest.sh` 退出 0。工作區摘要 143/143、Inspector Ask 115/115，GPU 與環境清理檢查均通過。六輪開關工作區的記憶體從第二輪 130.4 MiB 到第六輪 131.3 MiB。
- 變更 schema 與 scoped strict feature lint 皆退出 0。有 1 項活躍變更數提醒及 13 項 Swift 測試路徑分類警告。
- 全專案 strict feature lint 退出 1，與第五輪的輸出相同。18 項既有範圍外錯誤包含 6 項 user story 格式，以及 12 項把 `manual —` 前綴併入路徑所致的誤判。另有 86 項警告。
- Gherkin 驅動，兩份 feature 共 12 個 `@e2e` 與 13 個 `@behavior`。測試由 Swift 執行，未觸發 pytest Test Trust Audit。

本輪 **0 項開放 CRITICAL、0 項開放 WARNING、3 項既有開放建議**，開放數與第五輪相同，驗證通過，可封存。

如需擴大共享 `SessionIndex` 與 `HistoryModel` 的獨立審查範圍，可另跑 `/upbeat:verify ask-context-ai-digest full`。本輪日誌位於 `/private/tmp/upbeat-digest-r6.y8IIwQ/`。
