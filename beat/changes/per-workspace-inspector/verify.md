---
change: per-workspace-inspector
date: 2026-12-29
sha: 8735eea
mode: incremental
round: 3
base: 8735eea
findings:
  - { id: F1, severity: WARNING, dimension: 1C, scenario: "舊版面檔只有一個共用開關", file: "App/Sources/lmux-apptest/InspectorPerWorkspaceTests.swift:59", fix: "用含 2 個 workspace、inspectorVisible 為 false 的舊版 layout.json 走正式的 restoreLayout()，檢查兩個 workspace 都收合", status: fixed, reach: reachable }
  - { id: F2, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/lmux-apptest/InspectorAskTests.swift:1332", fix: "把註解與檢查名稱的 auto-collapses 改成顯示 C 自己的收合狀態，並還原 .digest", status: fixed, reach: reachable }
  - { id: F3, severity: WARNING, dimension: 5C, scenario: "", file: "App/README.md:122", fix: "寫明 inspectorVisible 每個 workspace 各存一份，頂層的值給舊版面檔使用", status: fixed, reach: reachable }
  - { id: F4, severity: SUGGESTION, dimension: 1C, scenario: "", file: "App/Sources/LmuxUI/Model.swift:1030", fix: "在問答暫時展開時建立新 workspace，檢查它是收合的", status: fixed, reach: reachable }
  - { id: F5, severity: SUGGESTION, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/Controller.swift:987", fix: "加一個同目錄切換的檢查：從收合切到展開的 workspace 時重新載入過期的脈絡摘要", status: fixed, reach: reachable }
  - { id: F6, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/WorkspaceDigestRuntimeTests.swift:675", fix: "workspace-digest 15 項與 liquid-glass-telemetry 1 項失敗；原始碼 8735eea 有相同失敗，與 worker-tab 的 F20 是同一批，需另外處理或由人標記 wontfix", status: fixed }
  - { id: F7, severity: CRITICAL, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/Regressions.swift:261", fix: "拖曳途中切換 workspace 的檢查在完整測試失敗 1 次、單獨重跑 10 次都通過；先和 8735eea 比對，確認是不是本 change 造成的。2026-12-29 使用者標記 wontfix：8735eea 也重現相同失敗（插入 1.5 秒主執行緒停頓，8735eea 1/130、本 change 3/162）。SwiftUI 沒送出拖曳結束時，Controller.swift:2189 會取消拖曳；另開 change 修", status: wontfix }
---

## Verify Report -- per-workspace-inspector（incremental，round 3）

沒有開著的發現。F1 到 F6 已修正，F7 由使用者標記 wontfix。本 change 的 5 個場景都有測試，而且全部通過。

所有修改都還沒 commit，所以 `sha` 與 `base` 都是修改前的 8735eea。範圍是 8735eea 加上工作目錄的差異：
- `git diff 8735eea -- App GLOSSARY.md` 的 SHA-256：`c97c4972b9e2171033800c480e7d687e5c29a75a6c94fee40f4b641db9a6b818`
- `InspectorPerWorkspaceTests.swift`（未追蹤）的 SHA-256：`17b504eb0ceafc8a9a337783a293ed57bfc95981722aacdb10f75af7efacfb75`

preset 是 minimal，所以由 1 個獨立子代理審查。它讀了上面這個版本，包含 F4、F5 的新測試。

這一輪沒有重跑測試。完整測試是在加入 F4、F5 的測試之前跑的；之後只改了測試，並重跑了受影響的兩組。

### Summary
| Dimension | Status | Issues |
|---|---|---|
| Gherkin Quality（1A） | pass | 0 |
| Gherkin Coverage（1B、1C） | pass | 0（F7 為 wontfix） |
| Proposal Alignment（2） | skipped（proposal: skipped） | 0 |
| Design Adherence（3） | skipped（design: skipped） | 0 |
| Code Quality（4） | pass | 0 |
| Living Docs Sync（5，advisory） | pass | 0 |

### Evidence Summary
| Gate | Status | Exit Code | Evidence |
|---|---|---|---|
| `apptest.sh`（完整，2026-12-29） | FAIL — 只有 F7，已標 wontfix | 1 | 3841 行 PASS、1 項檢查失敗加 1 行彙總 |
| `apptest.sh --inspector-ask` | PASS | 0 | 118 項通過，含 F4 的測試 |
| `apptest.sh --workspace-digest` | PASS | 0 | 144 項通過，含 F5 的測試 |
| `apptest.sh --gpu-idle` | PASS | 0 | 40/40 |
| 改壞正式程式驗證 F4、F5 的測試 | PASS | 1（預期失敗） | 兩組各只有新測試失敗；改回後 SHA-256 與原本相同 |
| F7 與 8735eea 比對 | 兩版都會失敗 | 0 | 見下一節 |
| validate-beat、lint-features --require-covered-by | PASS | 0 | 0 error、3 個 warning，與 round 1 相同 |
| lint-comments | INCOMPLETE — 不支援 Swift，讀到 0 個檔案 | 0 | 子代理逐行讀過 21 行新增註解 |
| test-trust-audit | SKIPPED — 沒有 Python／pytest 改動 | - | - |
| scenario-check | SKIPPED — 沒有並行、重試或外部副作用的改動，也沒有 design.md | - | - |

### F7 的調查結果（wontfix）
- **現象**：拖曳正常開始，落點也正確，但放開滑鼠時被取消，列回到原位。
- **原因**：拖曳途中主執行緒停頓約 1.5 秒時，SwiftUI 偶爾不送出拖曳結束。`Controller.swift:2189` 看到拖曳還在，就呼叫 `cancelSidebarDrag()`。
- **比對**：只重複這一段測試，並插入停頓。

| 版本 | 沒有停頓 | 插入停頓 |
|---|---|---|
| 本 change | 0/120 失敗 | 3/162 失敗 |
| 8735eea | 沒測 | 1/130 失敗 |

- 失敗次數太少，不能比較兩版的發生率。
- 兩版插入的停頓組合不完全相同；本 change 多測了幾種停頓時間。
- 本 change 沒有改拖曳手勢與取消的程式碼。
- 使用者決定另開 change 修。修好前，完整測試偶爾還會失敗。

### 場景與測試對照
| 場景 | 測試 |
|---|---|
| 收合只影響目前的 workspace | `InspectorPerWorkspaceTests.swift:26-40` |
| 新 workspace 沿用目前的開關 | `InspectorPerWorkspaceTests.swift:42-51` |
| 重開 lmux 後維持各自的開關 | `LiquidGlassWorkbenchTests.swift:946-950`、`:1125-1129` |
| 舊版面檔只有一個共用開關 | `InspectorPerWorkspaceTests.swift:58-90` |
| 問答暫時展開不影響其他 workspace | `InspectorAskTests.swift:1350-1363` |

### Testing Context
- Drive mode: gherkin-driven；Run mode: incremental，round 3，base 8735eea
- Config: testing.required = unset；Source: normal
- @e2e scenarios: 3；@behavior scenarios: 2；Modified files: 0
- 都是自動測試，沒有在顯示的 lmux 視窗手動操作

### Final Assessment
沒有開著的 CRITICAL 或 WARNING，可以封存。
