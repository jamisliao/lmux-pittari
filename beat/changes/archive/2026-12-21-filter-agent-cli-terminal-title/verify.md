---
change: filter-agent-cli-terminal-title
date: 2026-12-21
sha: cd405f3
mode: incremental
round: 2
findings:
  - { id: F1, severity: WARNING, dimension: 4, scenario: "重啟還原執行 agent 續接指令的終端機 tab 時退回顯示工作目錄名稱", file: "App/Sources/LmuxUI/Model.swift:459", fix: "Use ClaudeCommand.shellWords with whitespace fallback so quoted env values and paths with spaces stay a single token.", status: fixed, reach: reachable }
  - { id: F2, severity: WARNING, dimension: 1A, scenario: "all", file: "beat/changes/archive/2026-12-21-filter-agent-cli-terminal-title/features/filter-agent-cli-terminal-title.feature", fix: "Replace avoided GLOSSARY terms with **任務名稱**, **tab**/**終端機 tab**, and **workspace**.", status: fixed, reach: reachable }
---

## Verify Report -- filter-agent-cli-terminal-title

### Summary

| Dimension | Status | Issues |
|-----------|--------|--------|
| 1A — Gherkin Quality | pass | 0 (F2 fixed in round 2) |
| 1B — Gherkin Coverage | pass | 0 |
| 1C — Test Quality | pass | 0 |
| 2 — Proposal Alignment | skipped | 0 (`preset: minimal`) |
| 3 — Design Adherence | skipped | 0 (`preset: minimal`) |
| 4 — Code Quality | pass | 0 (F1 fixed in round 2) |
| 5 — Living Docs Sync (advisory) | pass | 0 |

### Evidence Summary

| Gate | Status | Exit Code | Evidence |
|------|--------|-----------|----------|
| `validate-beat.mjs --change filter-agent-cli-terminal-title` | PASS | 0 | 0 errors, 1 advisory warning (6 active changes) |
| `lint-features.mjs --require-covered-by` | PASS | 0 | 0 errors, 3 non-test-filename advisory warnings (`SidebarTabs.swift`) |
| `App/scripts/apptest.sh --sidebar-tabs` | PASS | 0 | 88/88 checks passed + 5/5 relaunch checks passed |
| `App/scripts/apptest.sh --titlebar` | PASS | 0 | 30/30 checks passed |
| `test-trust-audit` | SKIPPED — non-Python Swift change | N/A | N/A |
| `scenario-check` | SKIPPED — pure string filtering helper, no concurrency/retry/statechart boundary | N/A | N/A |

### CRITICAL
None.

### WARNING
None (F1, F2 resolved in `cd405f3` and verified in round 2).

### Final Assessment
All checks passed (0 critical, 0 warning). Ready for `/upbeat:archive`.
