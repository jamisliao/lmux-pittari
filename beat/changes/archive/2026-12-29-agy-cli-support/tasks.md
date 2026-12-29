# Antigravity (`agy` CLI) Support Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Integrate Google Antigravity (`agy` CLI) into lmux as a first-class supported agent with `~/.gemini/config/hooks.json` management, outside-lmux JSON stdout safety, camelCase payload normalization, multi-invocation state machine handling, UI/Menu/Settings integration, and `agy --resume` session restoration.

**Architecture:** Extend `HookInstaller.Target` with `rootKey` and `GroupStyle` so Claude Code, Codex CLI, and Antigravity share the byte-preserving `JSONText` / `Pristine` engine; pass event names via `lmux-hook agy <Event>` with pure-shell JSON fallbacks; normalize camelCase payloads in `HookEvent` and handle multi-call turns in `PaneAgent`; refactor all binary `agent == .codex` / `!pane.runsCodex` checks in `LmuxUI` to exhaustive `switch agent`.

**Tech Stack:** Swift 6 / SwiftPM (`Core/LmuxHooks`, `Core/lmux-hook`), AppKit + SwiftUI (`App/LmuxUI`), Swift Testing (`Core/Tests/LmuxHooksTests`), `lmux-apptest` (`App/Sources/lmux-apptest`).

## Global Constraints

- Global Antigravity config path is `~/.gemini/config/hooks.json` (overridable via `LMUX_AGY_HOOKS_PATH` for test isolation; shared across `agy` CLI, Antigravity IDE, and Antigravity 2.0 desktop app); foreign hook groups (e.g., `secret-and-env-guard`, `orca-status`) MUST remain byte-for-byte untouched.
- `PreToolUse` MUST output `{"decision":"allow"}\n` (Antigravity's neutral pass-through to the next hook/default policy) and NEVER `"auto_approve"`. `Stop` MUST also output `{"decision":"allow"}\n` to allow normal termination. The remaining events (`SessionStart`, `PreInvocation`, `PostInvocation`, `PostToolUse`) MUST output `{}\n`.
- Outside lmux (`LMUX_PANE_ID` unset or binary missing), hooks MUST emit valid JSON via pure-shell fallback without spawning `lmux-hook`. Inside lmux, hooks MUST use `exec` so `getppid()` resolves directly to `agy`.
- UI display name is `"Antigravity"` (Menu: `Install Antigravity Hooks…` / `Uninstall Antigravity Hooks…`).
- Non-goals: No Antigravity `transcript.jsonl` parsing (`AgyTranscript`), no History indexing, no Copy Original Reply, no Rewind/Undo Send, no Fork Session.

## Quality Principles

**Testing:** Tests verify behavior (return values, state changes, responses), not wiring.
If the main assertion is `toHaveBeenCalledWith`, rewrite to assert on the function's output.

**Code:** No single new file exceeds ~300 lines. If it grows past that, split into focused sub-modules.

---

### Task 1: Extend `HookInstaller.Target` & Engine for `rootKey` and `GroupStyle.agyLifecycle`

**Files:**
- Modify: `Core/Sources/LmuxHooks/HookInstaller.swift`
- Test: `Core/Tests/LmuxHooksTests/AgyInstallerTests.swift`

**Interfaces:**
- Consumes: Existing `JSONText`, `JSONValue`, `Pristine` in `Core/Sources/LmuxHooks/`.
- Produces:
  - `HookInstaller.Target.GroupStyle` (`.standard`, `.agyLifecycle`)
  - `HookInstaller.Target(events:argument:appends:rootKey:style:)` (defaults: `rootKey: "hooks"`, `style: .standard`)
  - `HookInstaller.command(hookPath:argument:event:style:) -> String` (shell-quoting `hookPath`, `argument`, and `event`)
  - Flat vs grouped support in `install`, `uninstall`, `status`, `planInstall`, `planUninstall`, `Kept(original:target:)`.

- [x] **Step 1: Write failing tests in `Core/Tests/LmuxHooksTests/AgyInstallerTests.swift`**
  - Test installing a `.agyLifecycle` target (`rootKey: "lmux"`) into:
    1. An empty/nil file (creates `{"lmux": { ... }}` with flat arrays for `SessionStart`/`PreInvocation`/`PostInvocation`/`Stop` and `{"matcher": "*", "hooks": [...]}` for `PreToolUse`/`PostToolUse`).
    2. A realistic `~/.gemini/config/hooks.json` containing foreign groups (`secret-and-env-guard`, `orca-status`), asserting foreign bytes are untouched and diff only adds `"lmux"`.
  - Test `HookInstaller.status(of:target:)` returns `isComplete == true` and all expected per-event commands; idempotent re-install produces `change.changed == false`.
  - Test `planUninstall`: pristine restore is byte-for-byte identical; edited-since-install uninstall removes only lmux handlers while preserving foreign hooks AND mixed non-lmux handlers inside `"lmux"` (both flat and grouped events).
  - Test duplicate `"lmux"` root keys, non-object `"lmux"`, and non-array event entries throw `InstallError.duplicateKey` / `InstallError.notAnObject`.
  - Test `HookInstaller.command(...)` with `hookPath` containing spaces and single quotes (e.g., `/Applications/My App's/lmux-hook`), and **execute the generated shell command via `/bin/sh -c`**:
    1. With `LMUX_PANE_ID` unset AND with non-existent `hookPath`: exits `0`, prints exact `{"decision":"allow"}\n` for `PreToolUse` and `Stop` (NEVER `"auto_approve"`) and `{}\n` for the other four events.
    2. With `LMUX_PANE_ID` set pointing to a mock executable: confirms `exec` replaces `sh`.

- [x] **Step 2: Run test to verify it fails**
  - Run: `swift test --package-path Core --filter AgyInstallerTests`
  - Expected: FAIL (compile error: `GroupStyle`, `rootKey`, `style` do not exist).

- [x] **Step 3: Implement minimal changes in `Core/Sources/LmuxHooks/HookInstaller.swift`**
  - Add `GroupStyle` enum and `rootKey`/`style` properties with backward-compatible defaults on `HookInstaller.Target`.
  - Add `command(hookPath:argument:event:style:)` (single-quote escaping `hookPath`, `argument`, and `event`), `desired(for:hookPath:target:)`, and `isFlatEvent(_:target:)`.
  - Parameterize `containsLmux(_:flat:)`, `strip(_:_:flat:)`, `removeLmux(_:event:target:keepEmpty:)`, `status(of:target:)`, `document(_:events:target:)`, `Kept.init(original:target:)`, `planUninstall`, `uninstall`, and `InstallError.description` to use `target.rootKey` and `target.style`.

- [x] **Step 4: Run tests to verify they pass**
  - Run: `swift test --package-path Core --filter "AgyInstallerTests|InstallerTests|CodexTests"`
  - Expected: PASS (new tests + zero regression on Claude/Codex installer tests).

- [x] **Step 5: Commit**
  - `git add Core/Sources/LmuxHooks/HookInstaller.swift Core/Tests/LmuxHooksTests/AgyInstallerTests.swift && git commit -m "feat(hooks): generalize HookInstaller.Target with rootKey and GroupStyle"`

---

### Task 2: Add `AgyHookInstaller` Facade and `AgentKind.agy`

**Files:**
- Create: `Core/Sources/LmuxHooks/AgyHookInstaller.swift`
- Modify: `Core/Sources/LmuxHooks/HookEvent.swift` (`AgentKind` enum only)
- Test: `Core/Tests/LmuxHooksTests/AgyInstallerTests.swift`

**Interfaces:**
- Consumes: `HookInstaller.Target` (from Task 1).
- Produces:
  - `AgentKind.agy` (`rawValue == "agy"`, `displayName == "Antigravity"`)
  - `AgyHookInstaller.events`, `AgyHookInstaller.target`, `AgyHookInstaller.defaultHooksPath(environment:)` (supports `LMUX_AGY_HOOKS_PATH` override for test isolation and empty `HOME` fallback), `AgyHookInstaller.isInstalled(environment:)`, `AgyHookInstaller.planInstall`, `AgyHookInstaller.planUninstall`, `AgyHookInstaller.status`, `AgyHookInstaller.isComplete`.

- [x] **Step 1: Add failing tests for `AgyHookInstaller` and `AgentKind.agy` in `AgyInstallerTests.swift`**
  - Test `AgentKind.agy.displayName == "Antigravity"` and `AgentKind(rawValue: "agy") == .agy`.
  - Test `AgyHookInstaller.defaultHooksPath`: standard `HOME`, empty `HOME == ""` fallback to `NSHomeDirectory()`, and `LMUX_AGY_HOOKS_PATH` override.
  - Test `AgyHookInstaller.isInstalled(environment:)` detects `~/.gemini/config`, `~/.gemini/antigravity-cli`, or executable `agy` on `PATH`.
  - Test `AgyHookInstaller.planInstall` / `planUninstall` / `isComplete` round-trip in a temp directory.

- [x] **Step 2: Run test to verify it fails**
  - Run: `swift test --package-path Core --filter AgyInstallerTests`
  - Expected: FAIL (`AgyHookInstaller` and `AgentKind.agy` not defined).

- [x] **Step 3: Add `AgentKind.agy` and create `Core/Sources/LmuxHooks/AgyHookInstaller.swift`**
  - Update `AgentKind` in `HookEvent.swift` with `case agy` and exhaustive `switch self` in `displayName`.
  - Create `AgyHookInstaller.swift` mirroring `CodexHookInstaller.swift` with `LMUX_AGY_HOOKS_PATH` override and empty-`HOME` guard.

- [x] **Step 4: Run tests to verify they pass**
  - Run: `swift test --package-path Core --filter AgyInstallerTests`
  - Expected: PASS.

- [x] **Step 5: Commit**
  - `git add Core/Sources/LmuxHooks/AgyHookInstaller.swift Core/Sources/LmuxHooks/HookEvent.swift Core/Tests/LmuxHooksTests/AgyInstallerTests.swift && git commit -m "feat(hooks): add AgyHookInstaller facade and AgentKind.agy"`

---

### Task 3: Extend `lmux-hook` CLI for `agy <Event>` Stdout Contract and `--agy` Flags

**Files:**
- Modify: `Core/Sources/lmux-hook/main.swift`
- Test: `Core/Tests/LmuxHooksTests/AgyCliContractTests.swift`

**Interfaces:**
- Consumes: `AgyHookInstaller.target`, `AgyHookInstaller.defaultHooksPath()`, `AgentKind.agy` (from Task 2).
- Produces:
  - `lmux-hook agy <Event>` hook mode (outputs `{"decision":"allow"}\n` for exact `"PreToolUse"` and `"Stop"` and `{}\n` for all other events/missing/unknown event, exit 0 on every path).
  - `lmux-hook install|uninstall|status --agy [--settings <path>] [--hook-path <path>] [--dry-run]`.

- [x] **Step 1: Write failing CLI contract tests in `Core/Tests/LmuxHooksTests/AgyCliContractTests.swift`**
  - Spawn the built `lmux-hook` binary and verify:
    1. Across all 6 event names (`SessionStart`, `PreInvocation`, `PostInvocation`, `PreToolUse`, `PostToolUse`, `Stop`) plus missing/unknown event name (`lmux-hook agy`, `lmux-hook agy Unknown`) with `LMUX_PANE_ID` unset: exit 0, exact `{"decision":"allow"}\n` for `PreToolUse` and `Stop`, `{}\n` for all others, NEVER `"auto_approve"`.
    2. With `LMUX_PANE_ID` + `LMUX_PANE_NONCE` + live `HookSocket`: transmits envelope with `agent == .agy` and `paneToken == <nonce>` AND emits exact JSON stdout.
    3. Early-exit / error paths with `LMUX_PANE_ID` set: empty stdin, malformed/non-JSON stdin, and unreachable `LMUX_SOCKET` all exit 0 and emit valid JSON stdout.
    4. `lmux-hook install --agy --settings <tmp>` / `status --agy` / `uninstall --agy` round-trips cleanly.
    5. `lmux-hook status --codex --agy` exits non-zero (mutually exclusive flags rejected).

- [x] **Step 2: Run test to verify it fails**
  - Run: `swift build --package-path Core --product lmux-hook && swift test --package-path Core --filter AgyCliContractTests`
  - Expected: FAIL (`lmux-hook agy` doesn't emit JSON stdout / `--agy` not recognized).

- [x] **Step 3: Implement `agy` mode and 3-way target parsing in `Core/Sources/lmux-hook/main.swift`**
  - Add `emitAgyResponse(event: String?)` writing `{"decision":"allow"}\n` for `"PreToolUse"` and `"Stop"`, else `{}\n` to `STDOUT_FILENO`.
  - Update `runHookMode(agent: AgentKind? = nil, event: String? = nil)` to call `emitAgyResponse` on every exit path when `agent == .agy`.
  - Handle `sub == AgentKind.agy.rawValue` (`runHookMode(agent: .agy, event: args.dropFirst().first)`).
  - Replace `let codex = args.contains("--codex")` with a 3-way selector (`claude` / `codex` / `agy`), rejecting `--codex` + `--agy` together.

- [x] **Step 4: Run tests to verify they pass**
  - Run: `swift build --package-path Core --product lmux-hook && swift test --package-path Core --filter AgyCliContractTests`
  - Expected: PASS.

- [x] **Step 5: Commit**
  - `git add Core/Sources/lmux-hook/main.swift Core/Tests/LmuxHooksTests/AgyCliContractTests.swift && git commit -m "feat(lmux-hook): add agy stdout contract and --agy management flags"`

---

### Task 4: Normalize Antigravity Payloads and Tool Metadata in `HookEvent` and `ToolCallStream`

**Files:**
- Modify: `Core/Sources/LmuxHooks/HookEvent.swift`
- Modify: `Core/Sources/LmuxHooks/ToolCallStream.swift`
- Modify: `Core/Sources/LmuxHooks/AgentState.swift` (exhaustive `switch` compile stub `case .preInvocation, .postInvocation: break`, replaced in Task 5)
- Test: `Core/Tests/LmuxHooksTests/AgyPayloadTests.swift`

**Interfaces:**
- Consumes: `AgentKind.agy` (from Task 2).
- Produces:
  - `HookEvent.Kind.preInvocation`, `HookEvent.Kind.postInvocation`
  - `HookEvent.invocationNum: Int?` (guarded with `CFBooleanGetTypeID()` against JSON booleans)
  - Dual-format camelCase parsing + event normalization (`PostToolUse`+non-empty `error` → `.postToolUseFailure`; `Stop`+`ERROR` → `.stopFailure`; `Stop`+`USER_CANCELED`/`USER_CANCELLED` → `.interrupt`)
  - PascalCase argument extraction in `HookEvent.argument(...)` and Antigravity `snake_case` mappings in `ToolCategory.from(name:)`.

- [x] **Step 1: Write failing payload & tool stream tests in `Core/Tests/LmuxHooksTests/AgyPayloadTests.swift`**
  - Parse realistic Antigravity JSON payloads for all 6 events (`SessionStart`, `PreInvocation` with `invocationNum: 0`, `PostInvocation`, `PreToolUse` with `toolCall: {id, name, args}`, `PostToolUse` with/without `error`, `Stop` with `"ERROR"`, `"error"`, `"USER_CANCELED"`, `"NO_TOOL_CALL"`, `"model_stop"`, and empty/whitespace `"error": "   "`).
  - Test malformed/type-confused payloads (`toolCall: "bad"`, `args: []`, `invocationNum: false`, `error: "   "`) decode safely without crashing or setting `invocationNum = 0`.
  - Assert `sessionID`, `transcriptPath`, `model`, `toolName`, `toolUseID`, `toolArgument` (`CommandLine`, `AbsolutePath`, `TargetFile`, `Query`, `query`, `Url`), `invocationNum`, and normalized `kind`.
  - Assert `ToolCategory.from(name:)` classifies Antigravity tools (`run_command`, `read_file`, `view_file`, `edit_file`, `write_to_file`, `replace_file_content`, `grep_search`, `find_by_name`, `list_dir`, `search_web`, `read_url_content`).
  - Assert `ToolCallStream` records `PreToolUse` + `PostToolUse(error: "exit status 1")` as `.failed` (matched by `toolUseID`).

- [x] **Step 2: Run test to verify it fails**
  - Run: `swift test --package-path Core --filter AgyPayloadTests`
  - Expected: FAIL (`missingEventName` on camelCase payloads, missing `.preInvocation`, wrong `ToolCategory`).

- [x] **Step 3: Implement normalization and metadata extraction in `HookEvent.swift`, `ToolCallStream.swift`, and compile stub in `AgentState.swift`**
  - Add `.preInvocation`, `.postInvocation`, and `invocationNum: Int?` (with `CFGetTypeID(num) != CFBooleanGetTypeID()` guard) to `HookEvent`.
  - Add camelCase fallbacks, trim/filter empty `error` strings to `nil`, and normalize `PostToolUse`+error / `Stop`+`terminationReason`.
  - Extend `HookEvent.argument(_:toolName:)` with Antigravity PascalCase keys (`CommandLine` with `collapseIfUnclosed`, path keys with basename extraction, search/URL keys).
  - Extend `ToolCategory.from(name:)` in `ToolCallStream.swift` with Antigravity `snake_case` tool names.
  - Add `case .preInvocation, .postInvocation: break` in `AgentState.swift` so `Core` compiles cleanly.

- [x] **Step 4: Run tests to verify they pass**
  - Run: `swift test --package-path Core --filter "AgyPayloadTests|EventParsingTests|ToolCallStreamTests"`
  - Expected: PASS.

- [x] **Step 5: Commit**
  - `git add Core/Sources/LmuxHooks/HookEvent.swift Core/Sources/LmuxHooks/ToolCallStream.swift Core/Sources/LmuxHooks/AgentState.swift Core/Tests/LmuxHooksTests/AgyPayloadTests.swift && git commit -m "feat(hooks): parse Antigravity camelCase payloads and tool metadata"`

---

### Task 5: Update `PaneAgent` State Machine and `ToolCallStream` Turn Accounting for Antigravity

**Files:**
- Modify: `Core/Sources/LmuxHooks/AgentState.swift`
- Modify: `Core/Sources/LmuxHooks/ToolCallStream.swift`
- Test: `Core/Tests/LmuxHooksTests/AgyStateTests.swift`

**Interfaces:**
- Consumes: `HookEvent.Kind.preInvocation`, `.postInvocation`, `invocationNum`, normalized `.stopFailure`/`.interrupt`/`.postToolUseFailure` (from Task 4).
- Produces:
  - `ToolCallStream.recordTurn()` (called from `PaneAgent.handle` only on new-turn `.preInvocation`)
  - `PaneAgent.handle(_:focused:)` transitions for `.preInvocation`, `.postInvocation`, `ask_question`, `ask_permission`, `PostToolUse` clearing `.needsInput`.

- [x] **Step 1: Write failing state-machine tests in `Core/Tests/LmuxHooksTests/AgyStateTests.swift`**
  - Multi-invocation turn: `.idle` → `PreInvocation(0)` → `.running` (`turnCount == 1`) → `PreToolUse(run_command)` → `PostToolUse` → `PreInvocation(1)` → stays `.running` (`turnCount` still `1`, `toolStream.entries` and latest tool summary intact) → `Stop("NO_TOOL_CALL")` → `.done` + `.done` alert.
  - Question & permission tools: `.running` → `PreToolUse(ask_question)` → `.needsInput(.question)` + alert → `PostToolUse(ask_question)` → `.running`; same for `ask_permission` → `.needsInput(.permission)`.
  - Error & cancel stops: `.running` → `Stop("ERROR")` → `.done` + `.failed` alert; `.running` → `Stop("USER_CANCELED")` → `.idle` with `alert == nil` and `notify == nil`.

- [x] **Step 2: Run test to verify it fails**
  - Run: `swift test --package-path Core --filter AgyStateTests`
  - Expected: FAIL (`.preInvocation` is a no-op stub, `ask_question`/`ask_permission` unhandled).

- [x] **Step 3: Implement Antigravity transitions in `AgentState.swift` and `ToolCallStream.swift`**
  - Add `mutating func recordTurn()` to `ToolCallStream`.
  - In `PaneAgent.handle`: on `.preInvocation`, start a new turn (clear `activeSubagents`/`awaitingBackgroundSubagents`/`usageLimitResets`, call `toolStream.recordTurn()`, transition `.running`) ONLY when `state == .idle || state == .done || e.invocationNum == 0`; when `state == .needsInput`, clear blocking dialog and resume `.running`; when already `.running`, keep state/turnCount/tools intact.
  - Recognize `ask_question` (`.needsInput(.question)`) and `ask_permission` (`.needsInput(.permission)`) in `.preToolUse`, and ensure `.postToolUse` clears `.needsInput` back to `.running`.

- [x] **Step 4: Run tests to verify they pass**
  - Run: `swift test --package-path Core --filter "AgyStateTests|AgentStateTests|BackgroundSubagentTests"`
  - Expected: PASS.

- [x] **Step 5: Commit**
  - `git add Core/Sources/LmuxHooks/AgentState.swift Core/Sources/LmuxHooks/ToolCallStream.swift Core/Tests/LmuxHooksTests/AgyStateTests.swift && git commit -m "feat(state): handle Antigravity PreInvocation, ask tools, and Stop transitions"`

---

### Task 6: Add `AgyCommand` Resume Builder and Integrate into `Persistence.swift`

**Files:**
- Create: `App/Sources/LmuxUI/AgyCommand.swift`
- Modify: `App/Sources/LmuxUI/Persistence.swift` (`resumeCommand`)
- Test: `App/Sources/lmux-apptest/Agy.swift` (create), `App/Sources/lmux-apptest/main.swift` (register `--agy`)

**Interfaces:**
- Consumes: `ClaudeCommand.shellQuote(_:)`, `ClaudeCommand.hasControlCharacter(_:)`, `ClaudeCommand.shellWords(_:)`, `ClaudeCommand.isSessionID(_:)`.
- Produces:
  - `AgyCommand.resume(argv: [String]?, sessionID: String) -> String`
  - `AgyCommand.isResume(_ argv: [String], session: String) -> Bool`
  - Exhaustive `switch agent` in `Persistence.swift:resumeCommand` re-parsing saved `.agy` commands safely.

- [x] **Step 1: Write failing tests in `App/Sources/lmux-apptest/Agy.swift` (`agyCommandChecks`) and register `--agy` in `main.swift`**
  - Test `AgyCommand.resume`:
    1. `argv: nil` → `"agy --resume <id>"`.
    2. Preserves safe flags: `--model`, `--mode`, `--effort`, `--agent`, `--add-dir` (repeatable), `--project`, `--sandbox`, `--dangerously-skip-permissions`, `--settings /path/to/file.json` (and `--settings=/path/to/file.json`).
    3. Strips one-shot, remote, unknown, positional, `--` trailing, and secret flags: `-p`/`--print`/`--prompt`, `-i`, `-c`, `-r`/`--resume`/`--conversation`, `--new-project`, `--output-format`, `--input-format`, `--json-schema`, `--log-file`, `--remote-control`, `--remote-agent`, `--api-key`, inline JSON `--settings '{"apiKey":"..."}'`, `--settings='{"apiKey":"..."}'`, leading-whitespace JSON `--settings ' {"k":1}'`, JSON arrays `[...]`, dangling `--settings`.
    4. Rejects control characters (`\n`, `\r`, `\x1b`) in exe/flag values (falls back to plain `agy --resume <id>`), validates `lastPathComponent == "agy"` for `argv[0]`, and shell-quotes metacharacters (`$(id)`, `` `id` ``, `; rm -rf /`, spaces, `'`).
  - Test `Persistence.swift:resumeCommand(_:saved:agent: .agy)`: valid saved command, mismatched session ID, shell-injection string (`rm -rf / ; agy --resume <id>`), `VAR=val` prefix, ANSI escapes, and non-UUID session ID.
  - Test `HookClient.replayable` rejects `GEMINI_API_KEY`, `GOOGLE_API_KEY`, and `ANTIGRAVITY_TOKEN`.

- [x] **Step 2: Run build to verify it fails**
  - Run: `swift build --package-path App --product lmux-apptest`
  - Expected: FAIL (`AgyCommand` not defined).

- [x] **Step 3: Create `App/Sources/LmuxUI/AgyCommand.swift` and update `App/Sources/LmuxUI/Persistence.swift`**
  - Implement `AgyCommand.resume(argv:sessionID:) -> String` and `AgyCommand.isResume(_:session:) -> Bool` mirroring `CodexCommand.swift`, with trimmed path-only `--settings` filter, `ClaudeCommand.hasControlCharacter` guard, `lastPathComponent == "agy"` check, and `ClaudeCommand.shellQuote`.
  - Update `Persistence.swift:resumeCommand` to exhaustive `switch agent` re-parsing saved `.agy` commands via `hasControlCharacter` + `shellWords` + `AgyCommand.isResume` + `AgyCommand.resume`.

- [x] **Step 4: Build and run `--agy` tests**
  - Run: `swift build --package-path App --product lmux-apptest && LMUX_STATE_DIR=$(mktemp -d) App/.build/debug/lmux-apptest --agy`
  - Expected: PASS.

- [x] **Step 5: Commit**
  - `git add App/Sources/LmuxUI/AgyCommand.swift App/Sources/LmuxUI/Persistence.swift App/Sources/lmux-apptest/Agy.swift App/Sources/lmux-apptest/main.swift && git commit -m "feat(resume): add AgyCommand safe resume builder and Persistence routing"`

---

### Task 7: Add `AgySetup` and Refactor `HooksSetup` / `CodexSetup` for Exhaustive `switch agent`

**Files:**
- Create: `App/Sources/LmuxUI/AgySetup.swift`
- Modify: `App/Sources/LmuxUI/HooksSetup.swift`
- Modify: `App/Sources/LmuxUI/CodexSetup.swift`
- Test: `App/Sources/lmux-apptest/Agy.swift`

**Interfaces:**
- Consumes: `AgyHookInstaller` (Task 2), `AgyCommand` (Task 6).
- Produces:
  - `AgyHooksSetup` (`onboardingDoneKey`, `updateOfferedKey`, `hooksPath()`, `planInstall`, `planUninstall`, `isInstalled`, `installedHookIsStale`)
  - `LmuxController.offerAgyHooksIfNeeded()`, `LmuxController.captureAgyResumeCommand(_:_:sessionID:)`
  - `@objc func installAgyHooksMenu(_:)`, `@objc func uninstallAgyHooksMenu(_:)` (in `HooksSetup.swift`, matching Codex)
  - Exhaustive `switch agent` across all 8 sites in `HooksSetup.swift` and full Claude → Codex → Antigravity onboarding chain across `HooksSetup.swift` and `CodexSetup.swift`.

- [x] **Step 1: Create `App/Sources/LmuxUI/AgySetup.swift`**
  - Mirror `CodexSetup.swift` with per-event `installedHookIsStale(hooksPath:hookBinary:)` (checking every event in `AgyHookInstaller.events`), `offerAgyHooksIfNeeded()`, and `captureAgyResumeCommand`.

- [x] **Step 2: Refactor `HooksSetup.swift` and chain from `CodexSetup.swift`**
  - Replace all 8 `agent == .codex ? ... : ...` sites in `HooksSetup.swift` with exhaustive `switch agent` covering `.claude`, `.codex`, `.agy`.
  - Add `@objc func installAgyHooksMenu(_:)` and `@objc func uninstallAgyHooksMenu(_:)` in `HooksSetup.swift`.
  - Chain `offerAgyHooksIfNeeded()` from `CodexSetup.swift:offerCodexHooksIfNeeded()` on its non-presenting early-return paths (lines 55, 58) AND on Codex first-run sheet dismissal in `HooksSetup.swift:177`.

- [x] **Step 3: Add `AgyHooksSetup` stale-check and planInstall/uninstall assertions to `App/Sources/lmux-apptest/Agy.swift`**
  - Verify `installedHookIsStale` detects when 1 of 6 events points to an old `lmux-hook` path.

- [x] **Step 4: Build and run `--agy`**
  - Run: `swift build --package-path App --product lmux-apptest && LMUX_STATE_DIR=$(mktemp -d) App/.build/debug/lmux-apptest --agy`
  - Expected: PASS.

- [x] **Step 5: Commit**
  - `git add App/Sources/LmuxUI/AgySetup.swift App/Sources/LmuxUI/HooksSetup.swift App/Sources/LmuxUI/CodexSetup.swift App/Sources/lmux-apptest/Agy.swift && git commit -m "feat(ui): add AgySetup and exhaustive AgentKind routing in HooksSetup and CodexSetup"`

---

### Task 8: Add Antigravity Menu Items and Settings → General Management UI

**Files:**
- Modify: `App/Sources/LmuxUI/Menu.swift`
- Modify: `App/Sources/LmuxUI/SettingsWindow.swift`

**Interfaces:**
- Consumes: `AgyHooksSetup`, `installAgyHooksMenu(_:)`, `uninstallAgyHooksMenu(_:)` (Task 7).
- Produces:
  - Menu items `Install Antigravity Hooks…` and `Uninstall Antigravity Hooks…`.
  - Settings → General "Antigravity hooks" status and Install/Update/Uninstall buttons.

- [x] **Step 1: Add Antigravity menu items in `App/Sources/LmuxUI/Menu.swift`**
  - Add `Install Antigravity Hooks…` and `Uninstall Antigravity Hooks…` right after Codex hooks items, wired to `#selector(installAgyHooksMenu(_:))` and `#selector(uninstallAgyHooksMenu(_:))`.

- [x] **Step 2: Add Antigravity hooks section in `App/Sources/LmuxUI/SettingsWindow.swift`**
  - Mirror the Codex hooks row in Settings → General (`AgyHooksSetup.isInstalled`, `installedHookIsStale`, Install / Update / Uninstall buttons).

- [x] **Step 3: Build `App`**
  - Run: `swift build --package-path App`
  - Expected: Build succeeds cleanly.

- [x] **Step 4: Commit**
  - `git add App/Sources/LmuxUI/Menu.swift App/Sources/LmuxUI/SettingsWindow.swift && git commit -m "feat(ui): add Antigravity hooks to Menu and Settings"`

---

### Task 9: Update `Agent.swift` for Antigravity Runtime Handling and Security Isolation

**Files:**
- Modify: `App/Sources/LmuxUI/Agent.swift`
- Test: `App/Sources/lmux-apptest/Agy.swift`

**Interfaces:**
- Consumes: `AgySetup.captureAgyResumeCommand` (Task 7), `HookEvent.Kind.preInvocation` (Task 4).
- Produces:
  - `.preInvocation` new-turn vs mid-turn UI handling (preserves `lastTool` on mid-turn calls, never triggers Claude Undo Send toast).
  - `captureResumeCommand` `.agy` branch, Antigravity `readOnlyTools`, agent-aware `describe(_:agent:)` & `body(_:agent:)`, `.claude`-only `interruptKeyPressed`.
  - Strict nested-agent (`isNestedClaude`) & `LMUX_PANE_NONCE` isolation for `.agy` (do NOT blindly rewrite PGID for arbitrary child shells; only normalize if `agy` actually uses a verified runner process, keeping `exec` as the primary path).

- [x] **Step 1: Update `App/Sources/LmuxUI/Agent.swift`**
  - Handle `.preInvocation` in `handleHook`: only clear `lastTool`/`failed` and call `attended` on a new turn (never trigger Claude Undo Send toast).
  - Update `captureResumeCommand` to exhaustive `switch pane.agentKind`.
  - Add Antigravity read-only tools (`read_file`, `view_file`, `list_dir`, `find_by_name`, `grep_search`, `search_web`, `read_url_content`, `list_permissions`) to `readOnlyTools`.
  - Update both `Self.describe(_:agent:)` and `Self.body(_:agent:)` (lines 250, 272, 886–905) so sidebar detail and macOS notifications say `"Antigravity has a question"`.
  - Gate `interruptKeyPressed` to `pane.agentKind == .claude`.
  - Ensure `.agy` never enters Codex's `retiredPaneTokens` bypass path.

- [x] **Step 2: Add runtime & security assertions to `App/Sources/lmux-apptest/Agy.swift`**
  - Assert nested `agy` (child PGID with `fg` in `ancestorGroups`) is rejected by `acceptHook`.
  - Assert foreign PGID for a different session is rejected by `acceptHook`.
  - Assert `.agy` events with missing or mismatched `LMUX_PANE_NONCE` are dropped.
  - Assert mid-turn `PreInvocation(1)` preserves `pane.lastTool` and does not wipe state.

- [x] **Step 3: Build and run `--agy`**
  - Run: `swift build --package-path App --product lmux-apptest && LMUX_STATE_DIR=$(mktemp -d) App/.build/debug/lmux-apptest --agy`
  - Expected: PASS.

- [x] **Step 4: Commit**
  - `git add App/Sources/LmuxUI/Agent.swift App/Sources/lmux-apptest/Agy.swift && git commit -m "feat(agent): support Antigravity lifecycle, read-only tools, and security isolation in Agent.swift"`

---

### Task 10: Guard `MessageActions.swift` and `Rewind.swift` for Antigravity

**Files:**
- Modify: `App/Sources/LmuxUI/MessageActions.swift`
- Modify: `App/Sources/LmuxUI/Rewind.swift`

**Interfaces:**
- Consumes: `AgentKind.agy` (Task 2).
- Produces:
  - Agent-aware `foregroundName` (`"Antigravity"`), `runningProcess` close confirmation (`"Antigravity is still running."`), and `copyOriginal` toast.
  - Claude-only guards (`pane.agentKind == .claude`) on hover rewind/edit (`editable`, `bar`, Undo Send) in `MessageActions.swift` and `Rewind.swift`.
  - `.agy` guards on `MessageActions.swift:refreshTurns` and `loadTurns` so Antigravity `transcript.jsonl` is never fed to Claude's `TranscriptIndex`.

- [x] **Step 1: Update `App/Sources/LmuxUI/MessageActions.swift` and `App/Sources/LmuxUI/Rewind.swift`**
  - Update `foregroundName`, `runningProcess`, and `copyOriginal` with exhaustive `switch pane.agentKind`.
  - Gate hover rewind/edit (`editable`, `bar`, Undo Send) in `MessageActions.swift` and `Rewind.swift` on `pane.agentKind == .claude`.
  - Guard `refreshTurns` and `loadTurns` in `MessageActions.swift` to return early when `pane.agentKind == .agy`.

- [x] **Step 2: Build `App`**
  - Run: `swift build --package-path App`
  - Expected: Build succeeds cleanly.

- [x] **Step 3: Commit**
  - `git add App/Sources/LmuxUI/MessageActions.swift App/Sources/LmuxUI/Rewind.swift && git commit -m "refactor(ui): guard MessageActions and Rewind for Antigravity panes"`

---

### Task 11: Update `Model.swift`, `Titles.swift`, and `AgentTelemetryStore.swift` for Antigravity

**Files:**
- Modify: `App/Sources/LmuxUI/Model.swift`
- Modify: `App/Sources/LmuxUI/Titles.swift`
- Modify: `App/Sources/LmuxUI/AgentTelemetryStore.swift`

**Interfaces:**
- Consumes: `AgentKind.agy` (Task 2).
- Produces:
  - Generic terminal title filter (`"agy"`, `"antigravity"`) in `Model.swift`.
  - `.agy` guard in `Titles.swift` (`refreshTitleFromClaude` / `scheduleTelemetryRefresh`) + agent-aware `promptRenamePane`.
  - `"antigravity"` agent label in `AgentTelemetryStore.swift`.

- [x] **Step 1: Update `Model.swift`, `Titles.swift`, and `AgentTelemetryStore.swift`**
  - Add `"agy"` and `"antigravity"` to generic terminal title filter in `Model.swift`.
  - Guard `Titles.swift` so `.agy` panes never invoke Claude's `TranscriptIndex`, and use `pane.agentKind.displayName` in `promptRenamePane`.
  - Update `AgentTelemetryStore.swift` to emit `"antigravity"` for `.agy` instead of falling back to `"claude"`.

- [x] **Step 2: Build `App` and audit remaining binary `.codex` checks**
  - Run: `swift build --package-path App`
  - Run: `grep -rn "agentKind == \.codex\|runsCodex" App/Sources/LmuxUI/` and verify no unintended `.agy` fallthroughs remain.

- [x] **Step 3: Commit**
  - `git add App/Sources/LmuxUI/Model.swift App/Sources/LmuxUI/Titles.swift App/Sources/LmuxUI/AgentTelemetryStore.swift && git commit -m "feat(ui): support Antigravity titles, transcript guard, and Inspector telemetry"`

---

### Task 12: Automated E2E Tests, `apptest.sh` Wiring, Coverage Annotations & Full Regression

**Files:**
- Modify: `App/Sources/lmux-apptest/Agy.swift`
- Modify: `App/Sources/lmux-apptest/main.swift`
- Modify: `App/scripts/apptest.sh`
- Modify: `beat/changes/agy-cli-support/features/agy-cli-support.feature` (add `# @covered-by:` annotations)

**Interfaces:**
- Consumes: All tasks 1–11.
- Produces:
  - Automated E2E test phases `--agy` and `--agy-restore` wired into `App/scripts/apptest.sh` (with `LMUX_AGY_HOOKS_PATH="$T/agy-hooks.json"` test isolation, executed by `--quick`).
  - Complete `# @covered-by:` scenario traceability in `agy-cli-support.feature`.

- [x] **Step 1: Add headless E2E & restore checks to `App/Sources/lmux-apptest/Agy.swift` and register `--agy-restore` in `main.swift`**
  - Drive a headless `LmuxController` with real `lmux-hook agy <Event>` payloads and assert:
    1. Menu contains `Install Antigravity Hooks…` and `Uninstall Antigravity Hooks…`.
    2. `AgyHooksSetup.planInstall` diff only adds `"lmux"` to the isolated temp `hooks.json`.
    3. Active Antigravity pane reports `"Antigravity"` in `foregroundName`, `runningProcess` (⌘W prompt), `describe(.question)` / `body(.question)`, and `AgentTelemetryStore` (`"antigravity"`).
    4. Claude-only actions (Rewind / Undo Send / Claude `TranscriptIndex`) are disabled for `.agy`.
    5. `--agy-restore` verifies saved `.agy` session restores with `agy --resume <id>`.

- [x] **Step 2: Isolate `LMUX_AGY_HOOKS_PATH` and wire `--agy` / `--agy-restore` in `App/scripts/apptest.sh`**
  - Export `LMUX_AGY_HOOKS_PATH="$T/agy-hooks.json"` in `App/scripts/apptest.sh` (preventing any access to real `~/.gemini/config/hooks.json`).
  - Add `--agy` and `--agy-restore` runs alongside `--codex` / `--codex-restore` (before the `--quick` exit).

- [x] **Step 3: Annotate all 8 scenarios in `beat/changes/agy-cli-support/features/agy-cli-support.feature` with `# @covered-by:`**
  - Map each `@behavior` and `@e2e` scenario to its concrete test file (`AgyInstallerTests.swift`, `AgyCliContractTests.swift`, `AgyPayloadTests.swift`, `AgyStateTests.swift`, `App/Sources/lmux-apptest/Agy.swift`).

- [x] **Step 4: Run full Core test suite and App integration suite**
  - Run: `swift test --package-path Core`
  - Run: `swift build --package-path App && App/scripts/apptest.sh --quick`
  - Expected: All Core tests and App `--quick` phases (including `--agy`, `--agy-restore`, `--codex`, `--codex-restore`, `--security`) PASS with zero regressions.

- [x] **Step 5: Commit**
  - `git add App/Sources/lmux-apptest/Agy.swift App/Sources/lmux-apptest/main.swift App/scripts/apptest.sh beat/changes/agy-cli-support/features/agy-cli-support.feature && git commit -m "test(agy): add automated E2E apptest phases, isolation, and feature coverage annotations"`
