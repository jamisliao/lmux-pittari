---
change: inspector-terminal-cli
date: 2026-12-17
sha: 14b3e4e
mode: incremental
round: 4
base: 88ad10f
findings:
  - { id: F1, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/InspectorControl.swift:34", fix: "When token lookup returns nil and allowExternalSend is true, check callerPane(token: nil, peerPID: peerPID) and bind any in-app pane strictly to its own workspace.", status: fixed, reach: reachable }
  - { id: F2, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/lmux-cli/main.swift:81", fix: "Copy the iterator before peeking two hex digits in unescape(_:) and only advance it when both form a valid hex byte so non-hex characters are not dropped.", status: fixed, reach: reachable }
  - { id: F3, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/InspectorControl.swift:178", fix: "Validate secureKeyboardEntry, existing.passwordInput, and existing.inputHeld before revealing or launching the Inspector terminal in handleInspectorSend.", status: fixed, reach: reachable }
  - { id: F4, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/lmux-cli/main.swift:415", fix: "Parse --workspace, --background, --no-open, and -- in a single sequential pass over tail that stops flag parsing at -- or the first positional argument.", status: fixed, reach: reachable }
  - { id: F5, severity: WARNING, dimension: 1C, scenario: "從中央終端機送出指令時自動開啟 Inspector 終端機、不搶焦點並可讀取輸出", file: "App/Sources/lmux-apptest/InspectorTerminalControlTests.swift:278", fix: "Add tests covering handleInspectorOpen, isInspectorPeer self-caller denial, error string assertions on rejected calls, and end-to-end lmux-cli invocations including -- and malformed \\x handling.", status: fixed, reach: reachable }
  - { id: F6, severity: SUGGESTION, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/InspectorControl.swift:65", fix: "Skip restoring previousResponder after showInspectorTab(.terminal) when it is a descendant of root?.rightInspectorHost or detached from window.", status: fixed, reach: reachable }
  - { id: F7, severity: SUGGESTION, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/InspectorControl.swift:77", fix: "Trigger layout after openInspectorTerminal so first-launch responses report visible accurately when already attached.", status: fixed, reach: reachable }
  - { id: F8, severity: SUGGESTION, dimension: 5C, scenario: "*", file: "skills/lmux/SKILL.md:41", fix: "Document \\x1a (Ctrl-Z) in the lmux inspector send bullet and mention right Inspector terminal control in the skill frontmatter description.", status: fixed, reach: reachable }
---

# Verification Report: inspector-terminal-cli

- **Date**: 2026-12-17
- **Revision**: `14b3e4e`
- **Mode**: `incremental` (round 4, base `88ad10f` — last completed Beat verify subagent run; `36d683d..14b3e4e` only updated `status.yaml`/`verify.md`)
- **Preset**: `standard` (2 independent subagents in parallel: Verification + Code Reviewer)
- **What was re-read**: `88ad10f..14b3e4e` diff (8 files: `SurfaceView.swift`, `InspectorControl.swift`, `InspectorTerminalControlTests.swift`, `lmux-cli/main.swift`, `inspector-terminal-cli.feature`, `status.yaml`, `verify.md`, `skills/lmux/SKILL.md`), all change artifacts (`proposal.md`, `tasks.md`, `inspector-terminal-cli.feature`, `status.yaml`, `verify.md`), and all 8 prior findings (`F1`–`F8`).
- **What was not re-read**: Unmodified files from `0f2158f` (`ControlServer.swift`, `InspectorTerminal.swift`, `InspectorTerminalTests.swift`, `App/scripts/apptest.sh`) and untouched Gherkin scenarios (1, 3, 4, 5) beyond the new test assertions added in the diff.
- **Shared files touched**: `App/Sources/LmuxTerminal/SurfaceView.swift` (`sendText(_:)`) and `App/Sources/lmux-cli/main.swift` (`unescape(_:)`) are shared with `lmux send`. If you want an unrelated `lmux send` sweep, run `/upbeat:verify inspector-terminal-cli full` (optional; not required for archive).
- **Automated Tests (Step 4 — always full)**:
  - E2E: `App/scripts/apptest.sh --inspector-terminal cli-control` — **PASS (39/39 checks passed, hygiene PASS)**
  - Behavior: none configured (`@behavior` scenarios: 0)
- **Lint (Step 2b)**:
  - `validate-beat.mjs --change inspector-terminal-cli` — 0 error(s), 1 warning(s) (unrelated: 6 active changes in `beat/changes/`)
  - `lint-features.mjs --require-covered-by beat/changes/archive/2026-12-17-inspector-terminal-cli/features/inspector-terminal-cli.feature` — 0 error(s), 0 warning(s)
- **Test Trust Audit (Step 4b)**: skipped (Swift project; no Python/pytest tests).

## Summary

| Dimension | Status | Open Issues |
|-----------|--------|-------------|
| Gherkin Quality (1A) | pass | 0 |
| Gherkin Coverage (1B) | pass | 0 |
| Test Quality (1C) | pass | 0 (`F5` confirmed fixed) |
| Proposal Alignment (2) | pass | 0 |
| Design Adherence (3) | skipped | 0 (`design.md` skipped) |
| Code Quality (4) | pass | 0 (`F1`–`F4`, `F6`, `F7` confirmed fixed) |
| Living Docs Sync (5, advisory) | pass | 0 (`F8` confirmed fixed) |

- **CRITICAL**: 0 open
- **WARNING**: 0 open (`F1`–`F5` all confirmed fixed)
- **SUGGESTION**: 0 recorded open (`F6`–`F8` all confirmed fixed; `+3 suggestions not recorded` per round 4 convergence cap)
- **Status**: `passed` — Converged (zero open CRITICAL). Ready for `/upbeat:archive inspector-terminal-cli`.

## Unrecorded Suggestions (Round 4 Cap — Informational Only)

1. `skills/lmux/SKILL.md:41` (`reach: reachable`): include optional `[--]` separator in `lmux inspector send [--background] [--no-open] [--] TEXT` synopsis for parity with CLI `usage()`.
2. `App/Sources/LmuxUI/InspectorControl.swift:22` (`reach: reachable`): collapse the duplicate `pane(token:)` lookup in `resolveInspectorWorkspace` into a single non-empty token block.
3. `App/Sources/LmuxUI/InspectorControl.swift:155` (`reach: speculative`): `mode: "all"` relies solely on the 1 MiB `tailUTF8` cap if `terminal.scrollbar` is `nil` (before the first scrollbar update).

## Previous Findings Re-check

- **F1** (`WARNING`, dim 4): **fixed** — `InspectorControl.swift:38-49` gates tokenless `_peerpid` callers with `allowExternalSend` and binds strictly to their own workspace; `:22-24` rejects non-empty invalid tokens.
- **F2** (`WARNING`, dim 4): **fixed** — `main.swift:84-92` copies iterator before peeking and enforces `isHexDigit`, valid `UInt8`, and `byte != 0`.
- **F3** (`WARNING`, dim 4): **fixed** — `InspectorControl.swift:207-219` validates `secureKeyboardEntry`, `passwordInput`, and `inputHeld` before reveal/launch.
- **F4** (`WARNING`, dim 4): **fixed** — `main.swift:420-458` parses flags in a single sequential pass, rejecting unrecognized leading `-` flags and stopping at `--` or first positional argument.
- **F5** (`WARNING`, dim 1C): **fixed** — `InspectorTerminalControlTests.swift` covers `handleInspectorOpen`, `isInspectorPeer` self-caller denial, error strings, and full `lmux` CLI binary E2E checks (39/39 passing).
- **F6** (`SUGGESTION`, dim 4): **fixed** — `InspectorControl.swift:75-90` skips restoring `previousResponder` when inside `rightInspectorHost` or detached.
- **F7** (`SUGGESTION`, dim 4): **fixed** — `InspectorControl.swift:66-85, 220-222` launches before layout/reveal and checks `needsReveal || launchedNew || terminal.window !== window`.
- **F8** (`SUGGESTION`, dim 5C): **fixed** — `skills/lmux/SKILL.md:3, 41-42` documents `\x1a` (Ctrl-Z) and right Inspector terminal control in frontmatter description.
