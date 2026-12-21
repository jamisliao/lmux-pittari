---
change: fix-command-handoff-parsing-and-log
verdict: passed
date: 2026-12-21
sha: 978a413
mode: full
round: 1
critical: 0
warning: 0
---

# Verification Report: `fix-command-handoff-parsing-and-log`

## Evidence Summary

| Check | Scope | Result |
|---|---|---|
| Spec Verification Subagent | 5 Gherkin scenarios, proposal, tasks, GLOSSARY, security/permissions | PASS (0 CRITICAL, 0 WARNING) |
| Code Reviewer Subagent | `main..HEAD` across `LmuxTranscript` & `LmuxUI` | PASS after applying all 4 WARNING fixes (`O_CLOEXEC`, atomic `rename` + `lstat` rotation, expanded Chinese negation prefixes, unspaced/English numeric counters) + `EINTR` retry + curly apostrophe + `Date().formatted(.iso8601)` |
| `swift test --package-path Core` | Full Core suite (`CommandHandoffTests` 18/18 + 223 Swift Testing tests) | PASS |
| `lmux-apptest --session-command-dock source parse-log` | App handoff source lifecycle (14/14) + parse-log JSONL/permissions/rotation/degradation (12/12) | PASS (26/26) |
| `lint-features.mjs --require-covered-by` | `command-handoff-parsing.feature` | PASS (0 errors) |

## Findings Ledger

- `F1` | severity: WARNING | status: fixed | file: `App/Sources/LmuxUI/CommandHandoffLogWriter.swift` | Added `O_CLOEXEC` and `EINTR` retry loop.
- `F2` | severity: WARNING | status: fixed | file: `App/Sources/LmuxUI/CommandHandoffLogWriter.swift` | Switched rotation to `lstat` regular non-empty check + overflow-safe size check + atomic `Darwin.rename`.
- `F3` | severity: WARNING | status: fixed | file: `Core/Sources/LmuxTranscript/LegacyCommandHandoff.swift` | Added `不要`, `不必`, `無需`, `不需要` to `markerExcludingPrefixes` and normalized curly apostrophe `’`.
- `F4` | severity: WARNING | status: fixed | file: `Core/Sources/LmuxTranscript/LegacyCommandHandoff.swift` | Rejected all-digit leading tokens and digit-leading non-ASCII counters (`2次`, `2 times`).
