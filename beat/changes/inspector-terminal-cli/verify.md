---
change: inspector-terminal-cli
date: 2026-12-17
sha: 36d683d
mode: full
round: 3
base: 88ad10f
findings:
  - { id: F1, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/InspectorControl.swift:34", fix: "When token lookup returns nil and allowExternalSend is true, check callerPane(token: nil, peerPID: peerPID) and bind any in-app pane strictly to its own workspace.", status: fixed, reach: reachable }
  - { id: F2, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/lmux-cli/main.swift:81", fix: "Copy the iterator before peeking two hex digits in unescape(_:) and only advance it when both form a valid hex byte so non-hex characters are not dropped.", status: fixed, reach: reachable }
  - { id: F3, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/InspectorControl.swift:178", fix: "Validate secureKeyboardEntry, existing.passwordInput, and existing.inputHeld before revealing or launching the Inspector terminal in handleInspectorSend.", status: fixed, reach: reachable }
  - { id: F4, severity: WARNING, dimension: 4, scenario: "", file: "App/Sources/lmux-cli/main.swift:415", fix: "Parse --workspace, --background, --no-open, and -- in a single sequential pass over tail that stops flag parsing at -- or the first positional argument.", status: fixed, reach: reachable }
  - { id: F5, severity: WARNING, dimension: 1C, scenario: "從中央終端機送出指令時自動開啟 Inspector 終端機、不搶焦點並可讀取輸出", file: "App/Sources/lmux-apptest/InspectorTerminalControlTests.swift:149", fix: "Add tests covering handleInspectorOpen, isInspectorPeer self-caller denial, error string assertions on rejected calls, and end-to-end lmux-cli invocations including -- and malformed \\x handling.", status: fixed, reach: reachable }
  - { id: F6, severity: SUGGESTION, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/InspectorControl.swift:65", fix: "Skip restoring previousResponder after showInspectorTab(.terminal) when it is a descendant of root?.rightInspectorHost or detached from window.", status: fixed, reach: reachable }
  - { id: F7, severity: SUGGESTION, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/InspectorControl.swift:77", fix: "Trigger layout after openInspectorTerminal so first-launch responses report visible accurately when already attached.", status: fixed, reach: reachable }
  - { id: F8, severity: SUGGESTION, dimension: 5C, scenario: "*", file: "skills/lmux/SKILL.md:41", fix: "Document \\x1a (Ctrl-Z) in the lmux inspector send bullet and mention right Inspector terminal control in the skill frontmatter description.", status: fixed, reach: reachable }
---

# Verification Report: inspector-terminal-cli

- **Date**: 2026-12-17
- **Revision**: `36d683d`
- **Mode**: full (round 3, base `88ad10f`; includes 19-round alternating full/incremental `pr-review` with 4 independent subagents per round)
- **Preset**: standard
- **Automated Tests**: `App/scripts/apptest.sh --inspector-terminal cli-control` — PASS (39/39 checks passed, hygiene PASS)
- **Lint**: `validate-beat.mjs --change inspector-terminal-cli` (0 errors, 1 unrelated active-changes warning), `lint-features.mjs --require-covered-by` (0 errors, 0 warnings)

## Summary

- **CRITICAL**: 0
- **WARNING**: 0 (all Round 1 warnings confirmed fixed)
- **SUGGESTION**: 0 open (`F7` fixed in `24449da` by launching before layout/reveal)
- **Status**: `passed` — Ready for PR / `/upbeat:archive`

## Additional Hardening & Decisions (`88ad10f..36d683d`)

- **Hardening**: rejected non-empty invalid/retired pane tokens (`265d0eb`), required strict hex digits and non-zero byte in CLI `unescape(_:)` plus NUL `flush()` guard in `SurfaceView.sendText(_:)` (`9d0d086`, `d4d497f`), rejected unrecognized leading `-` flags in `lmux inspector send` (`265d0eb`), capped `inspector-read` output at trailing 10,000 rows and 1 MiB UTF-8 (`265d0eb`, `d4d497f`), and checked `existing.window !== window` on non-background `inspector-send` (`6d9a6ca`).
- **Decisions confirmed**:
  1. `inspector read --all` retains the silent trailing 10,000-row / 1 MiB UTF-8 cap (documented in feature spec, `skills/lmux/SKILL.md`, and CLI usage).
  2. Shared `unescape(_:)` and `SurfaceView.sendText(_:)` stay shared across `lmux send` and `lmux inspector send`.
  3. `open --json` is documented in `usage()` and `skills/lmux/SKILL.md`; `--workspace` is documented in `usage()` for external `allowExternalSend` callers only.
  4. Workspace-scoped Inspector access via `LMUX_PANE_NONCE` and external `allowExternalSend` read/write reuse are accepted as designed.
