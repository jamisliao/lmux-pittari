---
change: titlebar-chip-full-path
date: 2026-12-21
sha: c258abc
mode: full
round: 1
findings:
  - { id: F1, severity: SUGGESTION, dimension: 1C, scenario: "視窗寬度充足時標題列資訊膠囊自然展開容納完整路徑", file: "App/Sources/lmux-apptest/LiquidGlass.swift:385", fix: "Capture the return value of the first waitFor(2) as shallowSettled and include it in r.check so a timeout on the shallow-path baseline cannot falsely satisfy the +100pt delta.", status: open, reach: speculative }
  - { id: F2, severity: SUGGESTION, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/TitlebarView.swift:97", fix: "Consider giving the workspace title (and optionally branch) a higher layoutPriority than the full path Text so medium-width windows (360-650pt) head-truncate the path before shrinking the title.", status: open, reach: reachable }
---

## Verify Report -- titlebar-chip-full-path

### Summary

| Dimension | Status | Issues |
|-----------|--------|--------|
| 1A — Gherkin Quality | pass | 0 |
| 1B — Gherkin Coverage | pass | 0 |
| 1C — Test Quality | pass | 1 suggestion (`F1`) |
| 2 — Proposal Alignment | skipped | 0 (`preset: minimal`) |
| 3 — Design Adherence | skipped | 0 (`preset: minimal`) |
| 4 — Code Quality | pass | 1 suggestion (`F2`) |
| 5 — Living Docs Sync (advisory) | pass | 0 |

### Evidence Summary

| Gate | Status | Exit Code | Evidence |
|------|--------|-----------|----------|
| `validate-beat.mjs --change titlebar-chip-full-path` | PASS | 0 | 0 errors, 1 advisory warning (6 active changes) |
| `lint-features.mjs --require-covered-by` | PASS | 0 | 0 errors, 2 non-test-filename advisory warnings (`LiquidGlass.swift`) |
| `App/scripts/apptest.sh --liquid-glass` | PASS | 0 | 104/104 checks passed (`shallowW=588.0`, `deepW=810.5`, `noOverlap=true`; both `displayPath` checks pass) |
| `App/scripts/apptest.sh --titlebar` | PASS | 0 | 30/30 checks passed |
| `test-trust-audit` | SKIPPED — non-Python Swift change | N/A | N/A |
| `scenario-check` | SKIPPED — pure path formatting / single-view layout, no concurrency/retry/statechart boundary | N/A | N/A |

### Strengths

- **Minimal, well-scoped production change** (`App/Sources/LmuxUI/TitlebarView.swift:57-59`, `TitlebarView.swift:142`): Introduces `TitlebarCenterChip.displayPath(for:)` delegating directly to `abbreviateHome(cwd)`, while leaving `compactPath(_:)` intact for `Model.swift:1103`.
- **Strong `@e2e` regression proof** (`App/Sources/lmux-apptest/LiquidGlass.swift:371-413`): Compares a shallow path against a deep path sharing the same leaf in a mounted 1200pt window (`renderedPillWidth > shallowPillWidth + 100`) plus non-overlap against `cluster` and `rightClusterHost`.
- **Thorough `@behavior` edge cases** (`App/Sources/lmux-apptest/LiquidGlass.swift:415-435`): Covers deep home-relative paths, exact home directory (`~`), deep external absolute paths, and home-prefix sibling paths.
- **Clean glossary sync** (`GLOSSARY.md:45-47`): Adds `**標題列資訊膠囊**` with definition and `_Avoid_` aliases.

### CRITICAL
None.

### WARNING
None.

### SUGGESTION
- `[F1]` (`1C`, speculative) — `App/Sources/lmux-apptest/LiquidGlass.swift:385`: Capture the return value of the first `waitFor(2)` as `shallowSettled` and include it in `r.check`.
- `[F2]` (`4`, reachable) — `App/Sources/LmuxUI/TitlebarView.swift:97`: Consider giving workspace title (and optionally branch) a higher `.layoutPriority` than the full path `Text` so medium-width windows head-truncate the path before shrinking the title.

### Testing Context
- Drive mode: gherkin-driven
- Config: testing.required = unset (default TDD)
- Source: normal
- @e2e scenarios: 1 (covered in `App/Sources/lmux-apptest/LiquidGlass.swift`)
- @behavior scenarios: 2 (covered in `App/Sources/lmux-apptest/LiquidGlass.swift`)
- Modified files: 0

### Final Assessment
All checks passed (0 critical, 0 warning, 2 suggestions). Ready for archive.
