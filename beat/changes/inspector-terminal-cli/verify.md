# Verification Report: inspector-terminal-cli

- **Date**: 2026-12-17
- **Revision**: `0f2158f`
- **Mode**: full (round 1)
- **Preset**: standard (2 independent subagents in parallel)
- **Automated Tests**: `App/scripts/apptest.sh --inspector-terminal cli-control` — PASS (15/15 checks passed, hygiene PASS)
- **Lint**: `validate-beat.mjs --change inspector-terminal-cli` (0 errors), `lint-features.mjs --require-covered-by` (0 errors, 0 warnings)

## Summary

- **CRITICAL**: 0
- **WARNING**: 5
- **SUGGESTION**: 3
- **Status**: `issues-found` (0 critical — converged on criticals; 5 actionable warnings identified for polish before archive)

## Dimension 1, 2, 3, 5 — Spec, Proposal, Tasks, Living Docs (Verification Subagent)

- **Dimension 1 (Gherkin)**: Behavior-level wording with zero leaked internal method names/constants; all 5 `@e2e` scenarios map to `@scenario` blocks. However, tests call `controller.handleControl(...)` directly rather than exercising `lmux-cli` over the control socket, and error assertions only check `ok == false`.
- **Dimension 2 (Proposal)**: All 6 items in `proposal.md` are implemented and aligned.
- **Dimension 3 (Tasks)**: All 8 tasks (1.1–4.2) are implemented and wired.
- **Dimension 5 (Living Docs)**: All 5 bolded terms match `GLOSSARY.md`; `skills/lmux/SKILL.md` documents all 4 subcommands (minor omission of `\x1a` and frontmatter mention).

## Dimension 4 — Code Quality (Senior Code Reviewer)

- **Strengths**: Clean reuse of `SurfaceView.sendKey(...)`, backward-compatible `focus: Bool = true` parameter, well-isolated `InspectorControl.swift` with `tailLines` over-fetch, CLI stdout sanitization via `clean(...)`, real PTY E2E assertions.
- **Warnings**: Cross-workspace bypass when `allowExternalSend` is on for an in-app pane without a token; `unescape(_:)` dropping characters on malformed `\x`; pre-validation reveal/launch side effect in `handleInspectorSend`; `--workspace` parsed after `--` in `lmux inspector send`; missing CLI / `inspector-open` / `isInspectorPeer` tests.

## Findings

- { id: F1, severity: warning, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/InspectorControl.swift:30", fix: "When token lookup returns nil and allowExternalSend is true, check callerPane(token: nil, peerPID: peerPID) and bind any in-app pane strictly to its own workspace.", status: open }
- { id: F2, severity: warning, dimension: 4, scenario: "", file: "App/Sources/lmux-cli/main.swift:80", fix: "Copy the iterator before peeking two hex digits in unescape(_:) and only advance it when both form a valid hex byte so non-hex characters are not dropped.", status: open }
- { id: F3, severity: warning, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/InspectorControl.swift:163", fix: "Validate secureKeyboardEntry, existing.passwordInput, and existing.inputHeld before revealing or launching the Inspector terminal in handleInspectorSend.", status: open }
- { id: F4, severity: warning, dimension: 4, scenario: "", file: "App/Sources/lmux-cli/main.swift:414", fix: "Parse --workspace, --background, --no-open, and -- in a single sequential pass over tail that stops flag parsing at -- or the first positional argument.", status: open }
- { id: F5, severity: warning, dimension: 1, scenario: "從中央終端機送出指令時自動開啟 Inspector 終端機、不搶焦點並可讀取輸出", file: "App/Sources/lmux-apptest/InspectorTerminalControlTests.swift:8", fix: "Add tests covering handleInspectorOpen, isInspectorPeer self-caller denial, error string assertions on rejected calls, and end-to-end lmux-cli invocations including \\x03 and -- handling.", status: open }
- { id: F6, severity: suggestion, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/InspectorControl.swift:52", fix: "Skip restoring previousResponder after showInspectorTab(.terminal) when it is a descendant of root?.rightInspectorHost or detached from window.", status: open }
- { id: F7, severity: suggestion, dimension: 4, scenario: "", file: "App/Sources/LmuxUI/InspectorControl.swift:60", fix: "Trigger layout after openInspectorTerminal so first-launch responses report visible accurately when already attached.", status: open }
- { id: F8, severity: suggestion, dimension: 5, scenario: "*", file: "skills/lmux/SKILL.md:41", fix: "Document \\x1a (Ctrl-Z) in the lmux inspector send bullet and mention right Inspector terminal control in the skill frontmatter description.", status: open }
