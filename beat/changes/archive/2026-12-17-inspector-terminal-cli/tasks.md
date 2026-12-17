# Tasks: inspector-terminal-cli

## 1. Terminal Control Keys & Non-Focusing Launch

- [x] 1.1 Update `SurfaceView.sendText(_:)` in `App/Sources/LmuxTerminal/SurfaceView.swift` to dispatch `\u{03}` (Ctrl-C), `\u{04}` (Ctrl-D), `\u{1A}` (Ctrl-Z), and `\u{1B}` (Esc) via `sendKey(...)`.
- [x] 1.2 Add `focus: Bool = true` parameter to `openInspectorTerminal(in:command:focus:)` in `App/Sources/LmuxUI/InspectorTerminal.swift` so programmatic launch can avoid stealing keyboard focus.

## 2. Control Server Workspace-Scoped Inspector Handlers

- [x] 2.1 Create `App/Sources/LmuxUI/InspectorControl.swift` implementing `handleInspectorStatus`, `handleInspectorOpen`, `handleInspectorRead`, and `handleInspectorSend` with:
  - `LMUX_PANE_NONCE` workspace scoping and cross-workspace denial
  - unauthenticated external denial when `allowExternalSend` is off, and self-caller denial for Inspector peers
  - auto-open and reveal without stealing `firstResponder`
  - secure password input rejection (`passwordInput || secureKeyboardEntry`)
  - `tailLines(_:count:)` slicing over sufficient viewport+scrollback rows for `--lines`
- [x] 2.2 Wire `inspector-status`, `inspector-open`, `inspector-read`, and `inspector-send` into `ControlServer.swift`.

## 3. CLI Subcommands & Agent Skill

- [x] 3.1 Add `lmux inspector status|open|read|send` and `\xHH` escape support in `App/Sources/lmux-cli/main.swift`.
- [x] 3.2 Document `lmux inspector` subcommands in `skills/lmux/SKILL.md`.

## 4. End-to-End Verification Tests

- [x] 4.1 Add `App/Sources/lmux-apptest/InspectorTerminalControlTests.swift` covering all 5 Gherkin scenarios with `@feature` and `@scenario` annotations.
- [x] 4.2 Register `cli-control` in `App/Sources/lmux-apptest/InspectorTerminalTests.swift` and `App/scripts/apptest.sh`.
