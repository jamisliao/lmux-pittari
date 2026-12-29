---
change: tab-child-idle-glyph-and-unread-badge
date: 2026-12-22
sha: 6328bfa
mode: full
round: 1
findings:
  - { id: F1, severity: SUGGESTION, dimension: 1A, scenario: "有未讀通知的終端機 tab 以未讀數字徽章取代狀態圖示", file: "beat/changes/archive/2026-12-22-tab-child-idle-glyph-and-unread-badge/features/sidebar-tab-tree.feature:113", fix: "Optionally clarify the Given step to specify an unfocused tab with unread notifications so it explicitly matches tabItems(selected:).", status: open, reach: reachable }
  - { id: F2, severity: SUGGESTION, dimension: 1C, scenario: "Tab 子列顯示該 tab 自己的 agent 狀態", file: "App/Sources/lmux-apptest/SidebarTabs.swift:302", fix: "Assert representative ring pixels or match a reference Circle().stroke(...) rendering if stricter color/shape guarding is desired.", status: open, reach: reachable }
  - { id: F3, severity: SUGGESTION, dimension: 1C, scenario: "有未讀通知的終端機 tab 以未讀數字徽章取代狀態圖示", file: "App/Sources/lmux-apptest/SidebarTabs.swift:336", fix: "Add a dark-mode and double-digit (e.g., unread: 12) row-level assertion to catch horizontal crowding or contrast regressions.", status: open, reach: reachable }
  - { id: F4, severity: SUGGESTION, dimension: 1C, scenario: "", file: "App/Sources/lmux-apptest/SidebarTabs.swift:265", fix: "Reuse a single offscreen helper returning NSBitmapImageRep? and derive raw bytes from bitmapData so each view is rendered once.", status: open, reach: reachable }
  - { id: F5, severity: SUGGESTION, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/SidebarTabs.swift:121", fix: "Add .fixedSize(horizontal: true, vertical: false).layoutPriority(1) on StateIndicator (or .lineLimit(1) on Badge) so long titles truncate before squeezing badge digits.", status: open, reach: speculative }
---

## Verify Report -- tab-child-idle-glyph-and-unread-badge

### Summary

| Dimension | Status | Issues |
|-----------|--------|--------|
| 1A — Gherkin Quality | pass | 1 suggestion (`F1`) |
| 1B & 1B+ — Gherkin Coverage & Semantic | pass | 0 |
| 1C — Test Quality | pass | 3 suggestions (`F2`, `F3`, `F4`) |
| 2 — Proposal Alignment | skipped | 0 (`preset: minimal`) |
| 3 — Design Adherence | skipped | 0 (`preset: minimal`) |
| 4 — Code Quality | pass | 1 suggestion (`F5`) |
| 5 — Living Docs Sync (advisory) | pass | 0 |

### Evidence Summary

| Gate | Status | Exit Code | Evidence |
|------|--------|-----------|----------|
| `validate-beat.mjs --change tab-child-idle-glyph-and-unread-badge` | PASS | 0 | 0 errors, 1 advisory warning (6 active changes) |
| `lint-features.mjs --require-covered-by beat/changes/archive/2026-12-22-tab-child-idle-glyph-and-unread-badge/features/sidebar-tab-tree.feature` | PASS | 0 | 0 errors, 0 warnings |
| `App/scripts/apptest.sh --sidebar-tabs` | PASS | 0 | `RESULT: PASS (111/111 checks passed)` (run on exact `Sidebar.swift` + `SidebarTabs.swift` bytes committed at `6328bfa`) |
| `App/scripts/apptest.sh --sidebar-tabs-restore` | PASS | 0 | `RESULT: PASS (5/5 checks passed)` |
| `test-trust-audit` | SKIPPED — non-Python Swift change | N/A | N/A |
| `scenario-check` | SKIPPED — pure view/glyph rendering change, no concurrency/retry/statechart boundary | N/A | N/A |

### Strengths

- **Minimal, well-scoped production change**: `StateIndicator` is called only by `SidebarTabChildRow` (`App/Sources/LmuxUI/SidebarTabs.swift:122`) and `StateGlyph` only by `StateIndicator` (`App/Sources/LmuxUI/Sidebar.swift:567`); `WorkspaceStatusPill` and `if !item.isPreview` remain intact.
- **Clean code matching `tasks.md`**: `StateIndicator.plain` simplifies to `if unread > 0 { Badge(count: unread) } else { StateGlyph(...) }`, and `StateGlyph` `case .idle:` uses `T.Colors.textTertiary.color` inside the 12×12 slot.
- **Strong false-pass guards**: `Badge(count: 2)` is verified non-blank in light and dark modes before equality comparison across all 5 states plus `running-waiting`; fail-closed defaults are used on `shotRep` nil returns.
- **Exact traceability & glossary sync**: Modified/added scenarios carry matching `// @scenario:` annotations and assertions; `GLOSSARY.md:79-81` defines `**失敗**`.

### CRITICAL
None.

### WARNING
None.

### SUGGESTION
- `[F1]` (`1A`, reachable) — `beat/changes/archive/2026-12-22-tab-child-idle-glyph-and-unread-badge/features/sidebar-tab-tree.feature:113`: Optionally clarify the Given step to specify an unfocused tab with unread notifications to explicitly match `tabItems(selected:)`.
- `[F2]` (`1C`, reachable) — `App/Sources/lmux-apptest/SidebarTabs.swift:302`: Assert representative ring pixels or match a reference `Circle().stroke(...)` rendering if stricter color/shape guarding is desired.
- `[F3]` (`1C`, reachable) — `App/Sources/lmux-apptest/SidebarTabs.swift:336`: Add a dark-mode and double-digit (e.g., `unread: 12`) row-level assertion to catch horizontal crowding or contrast regressions.
- `[F4]` (`1C`, reachable) — `App/Sources/lmux-apptest/SidebarTabs.swift:265`: Reuse a single offscreen helper returning `NSBitmapImageRep?` and derive raw bytes from `bitmapData` so each view is rendered once.
- `[F5]` (`4`, speculative) — `App/Sources/LmuxUI/SidebarTabs.swift:121`: Add `.fixedSize(horizontal: true, vertical: false).layoutPriority(1)` on `StateIndicator` (or `.lineLimit(1)` on `Badge`) so long titles truncate before squeezing badge digits.

### Testing Context
- Drive mode: gherkin-driven
- Config: testing.required = unset (default TDD)
- Source: normal
- Preset: minimal (single fresh independent subagent carrying verification + code-reviewer prompts)
- @e2e scenarios: 19 (2 touched by this change: 1 modified, 1 added)
- @behavior scenarios: 0
- Modified files: `beat/features/sidebar-tab-tree/sidebar-tab-tree.feature` (backup: `.feature.orig`)

### Final Assessment
All checks passed (0 critical, 0 warning, 5 suggestions). Ready for archive.
