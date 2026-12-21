# Fix Command Handoff Parsing & Add Trace Log Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Eliminate false-positive `ambiguous` command handoffs caused by assistant self-action prose and non-command snippets, and emit structured JSONL + `os.Logger` parse traces to `stateDir/logs/command-handoff.jsonl` on every reply parse.

**Architecture:** Fix `LegacyCommandHandoff` in `Core/Sources/LmuxTranscript` to check per-match excluding prefixes and validate `.ambiguous` snippets via `looksLikeShellCommand`. Introduce `CommandHandoffTrace` / `CommandHandoff.extractWithTrace(from:)` in `LmuxTranscript` so all parsing decisions are pure, testable data. Wire `SessionCommandHandoffs` in `App/Sources/LmuxUI` to append JSONL records via a dedicated `CommandHandoffLogWriter` with 1 MB rotation, `0700`/`0600` permissions, and `os.Logger` summary.

**Tech Stack:** Swift 6, SwiftPM (`Core` & `App` packages), XCTest (`LmuxTranscriptTests`), `lmux-apptest`, Apple `os.Logger`.

## Quality Principles

**Testing:** Tests verify behavior (return values, state changes, responses), not wiring.
If the main assertion is `toHaveBeenCalledWith`, rewrite to assert on the function's output.

**Code:** No single new file exceeds ~300 lines. If it grows past that, split into focused sub-modules.

## Global Constraints

- Keep `CommandHandoff.extract(from:)` backward-compatible with identical return type and behavior for all existing valid handoffs.
- Preserve parallel extraction of `lmux-command` fences, `Beat Handoff`, and valid legacy handoffs in the same reply (Option A).
- Log file lives under `paths.stateDir/logs/command-handoff.jsonl` (`0700` dir, `0600` file, 1 MB max size with `.1` rotation). Log write failures must never break command handoff extraction or UI updates.
- Every `@behavior` scenario in `beat/changes/archive/2026-12-21-fix-command-handoff-parsing-and-log/features/command-handoff-parsing.feature` must have executable test coverage with `@feature` / `@scenario` comments and `@covered-by` annotations.

---

### Task 1: Tighten LegacyCommandHandoff intent prefix and ambiguous snippet validation

**Files:**
- Modify: `Core/Sources/LmuxTranscript/LegacyCommandHandoff.swift`
- Test: `Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift`
- Feature: `beat/changes/archive/2026-12-21-fix-command-handoff-parsing-and-log/features/command-handoff-parsing.feature`

**Interfaces:**
- Consumes: `CommandHandoff.extract(from:)`
- Produces: Updated `LegacyCommandHandoff` intent matching and `looksLikeShellCommand` behavior

- [x] **Step 1: Write failing tests for scenarios 1, 2, and 3**
  In `Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift`, add tests annotated with `@feature: command-handoff-parsing.feature` and exact `@scenario:` titles covering:
  - Screenshot reply with `lmux-command` + `我會自己跑 N=2 (持續 60 秒...)` produces only 1 `.marked` item.
  - Self-action / system-action / negated phrases in Chinese (`我自己跑 ...`, `系統會自己跑 ...`, `已手動執行 ...`, `不用手動執行 ...`) and English (`I'll run manually: ls -la`, `We will run manually: ls -la`, `Don't run manually: ls -la`, `Let me run manually: ls -la`) produce 0 items.
  - Non-command prose (`請手動執行一次，...`, `請在終端機執行以下指令，...`), bare parameter assignments (`請自己跑 N=2 (...)`), numeric counters (`請手動執行 2 次，...`), and ambiguous placeholder snippets (`請自己執行 cd <dir>，然後確認`) produce 0 items.
  - Regression guard: multi-token env-var prefixed command (`請手動執行：FOO=1 swift test`) remains accepted as `.legacy`.
  - Mixed line (`我會自己跑壓測，完成後請你自己跑 \`git status --short\`。`) extracts `git status --short` as `.legacy`.
  - English clause-boundary punctuation (`If not, please run: ls -la`) still extracts `ls -la`.

- [x] **Step 2: Run targeted tests to verify red**
  Run: `swift test --package-path Core --filter CommandHandoffTests`
  Expected: FAIL on the new test methods.

- [x] **Step 3: Implement prefix exclusion and snippet validation in `LegacyCommandHandoff.swift`**
  - Unify `hasHandoffIntent(_:)` to delegate to `intentMarkerRange(in:) != nil`.
  - Scan all occurrences of each marker in `intentMarkerRange(in:)` and skip occurrences where `isExcludedMarkerMatch(marker:range:in:)` detects an immediately preceding Chinese self-action/system/negation prefix (`我`, `我會`, `我將`, `我已`, `我剛`, `我先`, `我來`, `讓我`, `幫你`, `會`, `已`, `剛`, `不`, `不用`, `無須`, `別`, `勿`, `沒`, `沒有`) or English clause-local prefix (`i`, `i'll`, `i've`, `i'm`, `i will`, `we`, `we'll`, `we've`, `we will`, `let me`, `don't`, `do not`, `never`, `not`).
  - In `.ambiguous` branch, require `looksLikeShellCommand(snippet) && !hasObviousPlaceholder(snippet)`.
  - In `looksLikeShellCommand(_:)`, reject single-token `KEY=VALUE` assignments, bare numbers, and numeric tokens followed by non-ASCII prose.

- [x] **Step 4: Run tests, update `@covered-by` annotations, and lint**
  Run: `swift test --package-path Core --filter CommandHandoffTests`
  Update `@covered-by: Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift` on scenarios 1, 2, 3 in `command-handoff-parsing.feature`, and run `lint-features.mjs`.
  Expected: PASS, 0 lint errors.

- [x] **Step 5: Commit Task 1**
  Commit `LegacyCommandHandoff.swift`, `CommandHandoffTests.swift`, and `command-handoff-parsing.feature`.

---

### Task 2: Add CommandHandoffTrace and extractWithTrace(from:) in LmuxTranscript

**Files:**
- Create: `Core/Sources/LmuxTranscript/CommandHandoffTrace.swift`
- Modify: `Core/Sources/LmuxTranscript/CommandHandoff.swift`
- Modify: `Core/Sources/LmuxTranscript/LegacyCommandHandoff.swift`
- Test: `Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift`
- Feature: `beat/changes/archive/2026-12-21-fix-command-handoff-parsing-and-log/features/command-handoff-parsing.feature`

**Interfaces:**
- Consumes: `CommandHandoff`, `MarkdownFenceScanner`, `BeatHandoffNext`, `LegacyCommandHandoff`
- Produces:
  - `public struct CommandHandoffTraceEvent: Codable, Equatable, Sendable` (`source`, `outcome`, `reason`, `marker`, `kind`, `commandPreview`, `snippetPreview`)
  - `public struct CommandHandoffTrace: Codable, Equatable, Sendable` (`events: [CommandHandoffTraceEvent]`)
  - `public struct CommandHandoffExtraction: Equatable, Sendable` (`handoffs: [CommandHandoff]`, `trace: CommandHandoffTrace`)
  - `CommandHandoff.extractWithTrace(from markdown: String) -> CommandHandoffExtraction`

- [x] **Step 1: Write failing test for scenario 4**
  In `Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift`, add a test annotated with `@feature: command-handoff-parsing.feature` and `@scenario: 解析回覆時產生結構化解析軌跡說明採用與略過依據` verifying:
  - `CommandHandoff.extractWithTrace(from:)` returns the expected `handoffs` and `trace.events`.
  - Accepted `lmux-command` fence records `source: .marked`, `outcome: .accepted`, `reason: "marked_fence"`, `kind: .marked`.
  - Skipped self-action prose (`我會自己跑 N=2 ...`) records `source: .legacy`, `outcome: .skipped`, `reason: "excluded_marker_prefix"` with `marker: "自己跑"`.
  - Skipped non-command ambiguous prose records `source: .legacy`, `outcome: .skipped`, `reason: "ambiguous_not_shell_command"`.
  - Long command/snippet previews are truncated to at most 200 characters and `CommandHandoffTrace` round-trips cleanly via `JSONEncoder`/`JSONDecoder`.

- [x] **Step 2: Run targeted tests to verify red**
  Run: `swift test --package-path Core --filter CommandHandoffTests`
  Expected: FAIL (missing `extractWithTrace` / `CommandHandoffTrace`).

- [x] **Step 3: Implement `CommandHandoffTrace.swift` and wire tracing in `CommandHandoff.swift` & `LegacyCommandHandoff.swift`**
  - Add `Codable` conformance to `CommandHandoff.Kind` in `CommandHandoff.swift`.
  - Define `CommandHandoffTraceEvent`, `CommandHandoffTrace`, `CommandHandoffExtraction`, and preview truncation helper (200 chars, collapsing newlines for clean single-line previews).
  - Have `CommandHandoff.extract(from:)` call `extractWithTrace(from:).handoffs`.
  - Record trace events for: `beatNext` accepted, `marked` accepted / skipped (reserved, unclosed, empty), `legacy` accepted (`legacy_fenced`, `legacy_inline`, `legacy_plain`, `legacy_ambiguous`) / skipped (`excluded_context`, `excluded_marker_prefix`, `intro_for_marked_fence`, `placeholder`, `ambiguous_not_shell_command`, `plain_not_shell_command`), and `merge` deduplicated (`dedup_kept_higher_priority` / `dedup_kept_existing`).

- [x] **Step 4: Run tests, update `@covered-by` annotation, and lint**
  Run: `swift test --package-path Core --filter CommandHandoffTests`
  Update `@covered-by: Core/Tests/LmuxTranscriptTests/CommandHandoffTests.swift` on scenario 4 in `command-handoff-parsing.feature`, and run `lint-features.mjs`.
  Expected: PASS, 0 lint errors.

- [x] **Step 5: Commit Task 2**
  Commit `CommandHandoffTrace.swift`, `CommandHandoff.swift`, `LegacyCommandHandoff.swift`, `CommandHandoffTests.swift`, and `command-handoff-parsing.feature`.

---

### Task 3: Add CommandHandoffLogWriter (JSONL + rotation + os.Logger) and wire into SessionCommandHandoffs

**Files:**
- Create: `App/Sources/LmuxUI/CommandHandoffLogWriter.swift`
- Modify: `App/Sources/LmuxUI/Paths.swift`
- Modify: `App/Sources/LmuxUI/Controller.swift`
- Modify: `App/Sources/LmuxUI/SessionCommandHandoffs.swift`
- Test: `App/Sources/lmux-apptest/SessionCommandDockTests.swift`
- Feature: `beat/changes/archive/2026-12-21-fix-command-handoff-parsing-and-log/features/command-handoff-parsing.feature`

**Interfaces:**
- Consumes: `CommandHandoff.extractWithTrace(from:)`, `CommandHandoffTrace`, `LmuxPaths.stateDir`
- Produces:
  - `LmuxPaths.commandHandoffLogFile: URL` (`stateDir/logs/command-handoff.jsonl`)
  - `public struct CommandHandoffLogRecord: Codable, Equatable, Sendable`
  - `public final class CommandHandoffLogWriter: Sendable` (serial background `DispatchQueue`, configurable `fileURL` and `maxBytes` default 1_048_576 bytes, `flush()` for deterministic tests, `.1` rotation replacing any existing `.1`, `0700`/`0600` permissions including post-rotation, silent failure degradation)

- [x] **Step 1: Write failing test for scenario 5**
  In `App/Sources/lmux-apptest/SessionCommandDockTests.swift`, add a test case `"parse-log"` annotated with `@feature: command-handoff-parsing.feature` and `@scenario: 應用程式解析回合回覆後將指令解析日誌寫入本機狀態目錄` verifying:
  - Triggering `SessionCommandHandoffs` reply extraction (and calling `commandHandoffLogWriter.flush()`) writes a valid JSONL record to `paths.commandHandoffLogFile` containing `paneID`, `sessionID`, `turnUUID`, `turnIndex`, `extractedCount`, and `events` (showing accepted `marked` and skipped `excluded_marker_prefix`).
  - POSIX permissions are `0700` on `stateDir/logs` and `0600` on `command-handoff.jsonl` (both before and after rotation).
  - `CommandHandoffLogWriter` rotates `command-handoff.jsonl` to `command-handoff.jsonl.1` (replacing an existing `.1` if present) when exceeding `maxBytes` and keeps the new record in the active file.
  - Writing to an unwritable path fails silently without throwing or breaking extraction.

- [x] **Step 2: Build and run targeted apptest to verify red**
  Run: `swift build --package-path App --product lmux-apptest`
  Expected: FAIL (missing `CommandHandoffLogWriter` / `commandHandoffLogFile`).

- [x] **Step 3: Implement `CommandHandoffLogWriter.swift`, `Paths.swift`, `Controller.swift`, and wire into `SessionCommandHandoffs.swift`**
  - Add `public var commandHandoffLogFile: URL` to `LmuxPaths` (`stateDir.appendingPathComponent("logs", isDirectory: true).appendingPathComponent("command-handoff.jsonl")`).
  - Implement `CommandHandoffLogWriter` using a serial background `DispatchQueue` (keeping `@MainActor` free of disk I/O), `flush()`, `0700` logs dir, `0600` file permissions (applied on create and after rotation), rotation at `maxBytes` (removing existing `.1` before moving) to `.1`, and `os.Logger(subsystem: "dev.lmux.app", category: "command-handoff")` summary line.
  - Store `lazy var commandHandoffLogWriter = CommandHandoffLogWriter(fileURL: paths.commandHandoffLogFile)` on `LmuxController` in `Controller.swift`.
  - In `SessionCommandHandoffs.swift`, replace `CommandHandoff.extract(from: markdown)` with `CommandHandoff.extractWithTrace(from: markdown)` and enqueue the `CommandHandoffLogRecord` via `commandHandoffLogWriter`.

- [x] **Step 4: Build, run apptest, update `@covered-by`, and run strict lint**
  Run: `swift build --package-path App --product lmux-apptest && App/.build/debug/lmux-apptest session-command-dock parse-log`
  Update `@covered-by: App/Sources/lmux-apptest/SessionCommandDockTests.swift` on scenario 5 in `command-handoff-parsing.feature`, and run `lint-features.mjs --require-covered-by`.
  Expected: PASS, 0 lint errors.

- [x] **Step 5: Commit Task 3**
  Commit `CommandHandoffLogWriter.swift`, `Paths.swift`, `Controller.swift`, `SessionCommandHandoffs.swift`, `SessionCommandDockTests.swift`, and `command-handoff-parsing.feature`.
