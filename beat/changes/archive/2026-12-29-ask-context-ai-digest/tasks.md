# ask-context-ai-digest Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a background local Apple Intelligence (`FoundationModels`) conversation digest pipeline cached in `sessions.db`, replace the Right Inspector "變更 (Diff)" tab with a cache-backed "脈絡摘要" (`脈絡`) tab, make footer Git stats read-only, and surface the cached workspace overview + expandable timeline in the Ask panel.

**Architecture:** The app's `HistoryModel` owns its non-thread-safe `SessionIndex` connection on its serial queue. The indexing helper uses an independent connection, so source validation and invalidation happen inside SQLite write transactions. A single coordinator runs model inference outside the history queue. Inspector and Ask show cache-backed snapshots guarded against source mutations, expiry and stale asynchronous loads.

**Tech Stack:** Swift 6 / SwiftUI / AppKit, SQLite3 (FTS5 + WAL + `secure_delete=ON`), macOS 26+ `FoundationModels` (isolated behind `#if canImport(FoundationModels)` and `@available(macOS 26, *)`), `swift test --package-path Core`, `App/scripts/apptest.sh`.

## Global Constraints

- Deployment target remains `.macOS(.v14)`; all `FoundationModels` imports/APIs MUST be guarded by `#if canImport(FoundationModels)` and `@available(macOS 26, *)`.
- Confine the app's `SessionIndex` to `HistoryModel.queue` and keep model inference outside that queue. Use SQLite transactions to synchronize with the indexing helper.
- Every `cwd` written to or queried from digest tables MUST be canonicalized via `canonicalDigestCwd(_:)` (`standardizedFileURL.resolvingSymlinksInPath().path`, stripping non-root trailing `/`).
- Only visible sessions (`sessions.hidden = 0`) may be digested; `purgeCopies(_:)`, `moveToTrash(_:)`, and `setHidden(_:_:)` MUST cascade-delete chunks by `session_id` and invalidate affected `cwd` cache within a single SQLite transaction (and before `PRAGMA wal_checkpoint(TRUNCATE)` in `purgeCopies`).
- Validate the visible session's source generation and the batch's canonical cwd when saving a chunk. Validate the overview's source workspace revision and input expiry when saving an overview. Perform both checks in the respective write transactions.
- Pair source payloads and their revisions in the same SQLite read snapshot, including pending turns, overview inputs, and UI snapshots. The indexing helper can write between statements on the app connection.
- `lmux-apptest` and benchmark runs MUST inject `UnavailableDigestModel` or a deterministic mock — never invoke the real system Apple Intelligence model.
- No manual UI settings toggle is added.
- Legacy persisted `inspectorTab == "diff"` MUST safely fall back to `.preview`.

## Quality Principles

**Testing:** Tests verify behavior (return values, state changes, responses), not wiring.
If the main assertion is `toHaveBeenCalledWith`, rewrite to assert on the function's output.

**Code:** No single new file exceeds ~300 lines. If it grows past that, split into focused sub-modules.

---

### Task 1: Core SQLite Digest Schema, Canonicalization & Cleanup in `LmuxSessions`

**Files:**
- Create: `Core/Sources/LmuxSessions/WorkspaceDigest.swift`
- Modify: `Core/Sources/LmuxSessions/SessionIndex.swift:153-188,688-695,794-854`
- Test: `Core/Tests/LmuxSessionsTests/WorkspaceDigestTests.swift`

**Interfaces:**
- Consumes: `SessionIndex`, `SQLiteDB` (`Core/Sources/LmuxSessions/SQLite.swift`)
- Produces:
  - `public func canonicalDigestCwd(_ raw: String) -> String`
  - `public struct WorkspaceDigestChunk: Sendable, Equatable, Identifiable { public let id: Int64; public let sessionID: String; public let cwd: String; public let startTurn: Int; public let endTurn: Int; public let startTimestamp: Date; public let endTimestamp: Date; public let summary: String; public let createdAt: Date }`
  - `public struct WorkspaceDigestSnapshot: Sendable, Equatable { public let cwd: String; public let overview: String?; public let latestChunkTimestamp: Date?; public let updatedAt: Date?; public let chunks: [WorkspaceDigestChunk] }`
  - `public struct DigestTurnInput: Sendable, Equatable { public let turn: Int; public let prompt: String; public let reply: String; public let timestamp: Date? }`
  - `public struct PendingDigestBatch: Sendable, Equatable { public let sessionID: String; public let cwd: String; public let startTurn: Int; public let endTurn: Int; public let startTimestamp: Date; public let endTimestamp: Date; public let turns: [DigestTurnInput] }`
  - `SessionIndex.pendingDigestBatches(limit:minBatchTurns:idleMinTurns:idleSeconds:excluding:now:) throws -> [PendingDigestBatch]`. Defaults are one batch, four turns, two idle turns, 60 seconds, an empty set of batch keys, and the current time. Use a hashable batch key shared with the coordinator.
  - `SessionIndex.pendingWorkspaceOverviews(limit:excluding:now:) throws -> [WorkspaceDigestSnapshot]` returns workspaces with recent chunks and a missing, expired or older-revision overview. Each result includes the exact chunk inputs and revision from one read snapshot.
  - `@discardableResult SessionIndex.saveDigestChunk(batch: PendingDigestBatch, summary: String, now: Date) throws -> Bool`.
  - `@discardableResult SessionIndex.saveWorkspaceOverview(cwd: String, overview: String, sourceRevision: Int64, earliestInputEnd: Date, latestInputEnd: Date, now: Date) throws -> Bool`.
  - `SessionIndex.prepareDigestRewind(sessionID:fromTurnUUID:transcriptBaseline:) throws -> Int64` invalidates affected results and records the rewind boundary. If the index has yet to see the UUID, persist session-wide suppression using the captured transcript identity and effective pre-mutation branch. `cancelDigestRewind(sessionID:generation:) throws` rolls back suppression only for the matching attempt when no mutation could have occurred.
  - `SessionIndex.digestInvalidations(after:) throws -> [DigestInvalidation]` exposes committed invalidations in monotonic order, with event ID, source session identity and affected canonical cwds. Use the previous cursor when a consumer still has cached data.
  - `SessionIndex.canReadAskTranscript(sessionID:path:) throws -> Bool` checks current visibility and the active rewind boundary against the captured source. It permits ordinary unindexed transcript sources and rejects a matching hidden, deleted, replaced or suppressed source. Preserve enough identity in deletion tombstones to distinguish an unindexed source from a removed one.
  - Add the source generation to `PendingDigestBatch`, and the workspace revision and next expiry to `WorkspaceDigestSnapshot`. Provide explicit public initializers for values constructed in App/tests.
  - `SessionIndex.recentWorkspaceDigest(cwd:windowSeconds:now:) throws -> WorkspaceDigestSnapshot`

- [x] **Step 1: Write failing unit tests in `Core/Tests/LmuxSessionsTests/WorkspaceDigestTests.swift`**

Cover:
1. `canonicalDigestCwd` normalizes symlink paths (`/tmp` vs `/private/tmp`) and strips trailing `/`.
2. Legacy DB migration: opening a pre-existing `sessions.db` created without digest tables seamlessly creates `session_digest_chunks` and `workspace_digest_cache`.
3. `pendingDigestBatches` triggers on >= 4 undigested turns, triggers on >= 2 turns when session is idle > 60s, ignores `hidden = 1` sessions, falls back to `sessions.updated` (or `now`) when `turns_fts.ts` is `NULL`, and excludes already-digested turns on subsequent calls.
4. `recentWorkspaceDigest(cwd:windowSeconds:10800:now:)` returns chunks across multiple sessions (simulating `/clear`) in chronological order within 3 hours, excludes chunks older than 3 hours and chunks from other `cwd`s, and returns cached `overview`.
5. `purgeCopies(_:)`, `moveToTrash(_:)`, and `setHidden(_:true)` cascade-delete `session_digest_chunks` for that `session_id` and invalidate `workspace_digest_cache` for that `cwd`.
6. Capture a pending batch, then separately purge while keeping its session row, hide and unhide it, rewrite its indexed input, and move it to Trash. Each case rejects the old batch. Reopen the DB through a second connection and verify the same rule.
7. Capture overview inputs, mutate their workspace via a second connection, and assert the old overview write is rejected. At the 3h boundary assert expiry when the oldest contributor ages out even if newer chunks remain.
8. Prepare rewind for an unindexed target, reopen the DB while the original branch remains on disk, and assert the old branch stays ineligible when indexed later. Verify suppression clears when the effective branch advances past the rewind and reindexing a changed cwd invalidates the old cache.
9. Insert a duplicate batch twice and assert it appears once. Verify invalid cwd, old history, ISO-8601 FTS timestamps, and the next eligible batch after an expired one.
10. Use two SQLite connections to pause a read after selecting source text and let the other connection invalidate it. Assert that pending batches and workspace snapshots cannot pair old inputs with the new version, and that a later write using the original version is rejected.
11. Suspend inference on an undigested append tail, append while changing that indexed tail, and assert the old batch is rejected even when no persisted chunk overlapped. Repeat with a persisted overlapping chunk and assert its overview is invalidated.
12. Seed recent chunks and missing, expired and lagging cached overviews. Reopen the database with no pending turns and assert the overview query finds each eligible workspace, honors cooldown before limiting, and omits fully expired workspaces.

- [x] **Step 2: Run test to verify it fails**

Run: `swift test --package-path Core --filter WorkspaceDigestTests`
Expected: FAIL (types and methods not yet defined)

- [x] **Step 3: Create `Core/Sources/LmuxSessions/WorkspaceDigest.swift` and extend `SessionIndex.swift`**

1. Add `session_digest_chunks` and `workspace_digest_cache` tables + `idx_digest_chunks_cwd_time` and `idx_digest_chunks_session` indexes to `SessionIndex.schema` (`CREATE TABLE/INDEX IF NOT EXISTS`).
2. Add persisted session generations and workspace revisions using additive migrations. Keep tombstones or allocate generations without reusing them across delete/reinsert. Add a unique chunk key for session and turn range. Advance workspace revision on chunk insertion or invalidation even when no overview row exists. Use the existing date parser for FTS timestamps, apply the recent window before selection, reject missing/blank/relative cwd, and keep chronological ordering deterministic. Cap each input batch at four turns and scope it to the indexed session cwd, the project path selected by `SessionIndex`.
3. Use a module-internal `invalidateDigest(forSessionID:)` shared by purge (before WAL truncation), Trash, hide, rewind, and reindex transactions. Advance session generation on any rewrite of indexed source content, including a changed append tail with no saved chunk. Delete overlapping chunks, invalidate caches under affected stored cwds, and record the invalidation event with the source identity in the same transaction. Release rewind suppression only on positive branch evidence that excludes the old suffix. For an unindexed UUID use the captured transcript baseline to distinguish actual branch progress from indexing the old transcript.
4. Use one SQL statement or an explicit read transaction for each payload and its version. For overview work, order eligible cwds by oldest work first and apply exclusions before the limit. Save using the transactional checks above, record the source revision and earliest/latest contributing end times, and expose the next expiry of a returned UI snapshot. Until expiry, a cache with a lagging revision can remain readable while remaining eligible for retry.

- [x] **Step 4: Run Core tests to verify pass**

Run: `swift test --package-path Core --filter WorkspaceDigestTests`
Expected: PASS (0 failures)

- [x] **Step 5: Commit**

```bash
git add Core/Sources/LmuxSessions/WorkspaceDigest.swift Core/Sources/LmuxSessions/SessionIndex.swift Core/Tests/LmuxSessionsTests/WorkspaceDigestTests.swift
git commit -m "feat(sessions): add workspace digest cache schema, queries, and privacy cleanup"
```

---

### Task 2: `LocalDigestModel` Protocol, Truncation/Sanitizer & `AppleIntelligenceDigestModel`

**Files:**
- Create: `App/Sources/LmuxUI/LocalDigestModel.swift`
- Create: `App/Sources/lmux-apptest/WorkspaceDigestTests.swift`
- Modify: `App/Sources/lmux-apptest/main.swift:90-100`
- Modify: `App/scripts/apptest.sh`

**Interfaces:**
- Consumes: `DigestTurnInput`, `WorkspaceDigestChunk` (`LmuxSessions`)
- Produces:
  - `public enum LocalDigestAvailability: Sendable, Equatable { case available, unsupportedOS, appleIntelligenceNotEnabled, modelNotReady, unavailable(String) }`
  - `public protocol LocalDigestModel: Sendable { var availability: LocalDigestAvailability { get }; func summarizeChunk(turns: [DigestTurnInput]) async throws -> String; func summarizeOverview(chunks: [WorkspaceDigestChunk]) async throws -> String }`
  - `public struct UnavailableDigestModel: LocalDigestModel`
  - `public struct AppleIntelligenceDigestModel: LocalDigestModel` (guarded with `#if canImport(FoundationModels)` and `@available(macOS 26, *)`, `maximumResponseTokens: 150`, 12s timeout)
  - `public enum DigestTextProcessor { static func formatTurnsPrompt(_ turns: [DigestTurnInput]) -> String; static func formatOverviewPrompt(_ chunks: [WorkspaceDigestChunk]) -> String; static func sanitize(_ raw: String, maxSentences: Int) -> String? }`

- [x] **Step 1: Register the digest suite in the Swift and shell runners, then write failing tests**

Add Swift dispatch for `--workspace-digest`. In `App/scripts/apptest.sh`, add a named runner with its own `LMUX_STATE_DIR` and explicit `--workspace-digest` argument. Call it from both a focused dispatch branch (before fallback) and the default CI suite. Use existing status and hygiene checks. Verify with a temporary failing digest assertion that both routes execute the digest case and both exit nonzero, then remove the temporary assertion.

Test:
1. `DigestTextProcessor.formatTurnsPrompt` truncates long prompts (first 120 + last 60 chars) and replies (first 180 + last 120 chars).
2. `DigestTextProcessor.sanitize` strips outer quotes and control characters, clamps to 2 sentences for overview, and returns `nil` for empty, too-short (< 6 chars), or JSON-leak/garbage fragments (e.g. stray `}` / `"summary":`).
3. `UnavailableDigestModel` reports `.unsupportedOS` / non-available and throws when invoked.
4. Exercise the timeout wrapper with an injected deadline and a mock that ignores cancellation until explicitly released. Assert the caller sees the timeout, the late result is discarded, and a second call cannot start underlying inference until the first exits. Limit overview input and record the expiry of the chunks actually sent.

- [x] **Step 2: Run build to verify it fails**

Run: `swift build --package-path App`
Expected: FAIL (`LocalDigestModel` not defined)

- [x] **Step 3: Implement `App/Sources/LmuxUI/LocalDigestModel.swift`**

Implement the model, sanitizer and SDK availability guards. Use `LanguageModelSession` with `GenerationOptions(maximumResponseTokens: 150)`. Race a retained model task against an injected deadline (12 seconds in production). On deadline, resolve the caller once and request cancellation. Keep the shared inference slot occupied until the original task exits and discard its late value. Apply the same wrapper to chunk and overview calls. Keep the wrapper independently testable without Foundation Models.

- [x] **Step 4: Run `--workspace-digest` apptest to verify pass**

Run: `App/scripts/apptest.sh --workspace-digest`
Expected: PASS

- [x] **Step 5: Commit**

```bash
git add App/Sources/LmuxUI/LocalDigestModel.swift App/Sources/lmux-apptest/WorkspaceDigestTests.swift App/Sources/lmux-apptest/main.swift App/scripts/apptest.sh
git commit -m "feat(ui): add LocalDigestModel protocol, sanitizer, and FoundationModels implementation"
```

---

### Task 3: `HistoryModel` Thread-Safe Async Digest Bridge & Mutation Callbacks

**Files:**
- Modify: `App/Sources/LmuxUI/History.swift:140-225,260-320`
- Modify: `App/Sources/LmuxUI/Rewind.swift`
- Test: `App/Sources/lmux-apptest/WorkspaceDigestTests.swift`

**Interfaces:**
- Consumes: `SessionIndex` digest methods (Task 1)
- Produces:
  - `HistoryModel.onDidRefresh: (@MainActor () -> Void)?`
  - `HistoryModel.onDidInvalidateDigest: (@MainActor ([DigestInvalidation]) -> Void)?` publishes committed source identities and affected cwds before triggering digest work.
  - `HistoryModel.pendingDigestBatches(limit:excluding:now:) async -> [PendingDigestBatch]` forwards Task 1 defaults, logs SQL errors and returns an empty list on failure.
  - `HistoryModel.pendingWorkspaceOverviews(limit:excluding:now:) async -> [WorkspaceDigestSnapshot]` bridges Task 1's overview work query.
  - `HistoryModel.canReadAskTranscript(sessionID:path:) async -> Bool` bridges the source check. A failed verification cannot publish raw context.
  - `@discardableResult HistoryModel.saveDigestChunk(batch:summary:now:) async -> Bool` mirrors Task 1.
  - `@discardableResult HistoryModel.saveWorkspaceOverview(cwd:overview:sourceRevision:earliestInputEnd:latestInputEnd:now:) async -> Bool` mirrors Task 1.
  - `HistoryModel.prepareDigestRewind(sessionID:fromTurnUUID:transcriptBaseline:) async throws -> Int64` and `cancelDigestRewind(sessionID:generation:) async throws` bridge Task 1 on the same queue. Capture the pre-mutation transcript identity and branch boundary from the active pane and its transcript before preparing. Retain the marker even if the current index has no matching row.
  - `HistoryModel.recentWorkspaceDigest(cwd:windowSeconds:now:) async -> WorkspaceDigestSnapshot` (logs error & returns empty `WorkspaceDigestSnapshot(cwd: canonicalDigestCwd(cwd), ...)` on SQLite failure)

- [x] **Step 1: Add failing behavior tests in `App/Sources/lmux-apptest/WorkspaceDigestTests.swift`**

Test:
1. Calling `recentWorkspaceDigest` and `saveDigestChunk` on a fresh `HistoryModel` (before `refreshNow()`) lazily opens `SessionIndex` on `HistoryModel.queue` and returns persisted chunks without crashing.
2. `refreshNow()` invokes `onDidRefresh`. Production `hide(_:)` and `moveToTrash(_:)`, rewind preparation, and helper reindex that rewrites indexed turns invoke `onDidInvalidateDigest` after commit. Assert the callback sees invalidated data, including when no model work is pending.
3. Resume a transcript from the archive while another transcript was rewritten, and assert its invalidation is delivered after restore-triggered reindex. Also simulate a refresh that commits one invalidation batch and fails later. Assert the committed invalidation is still delivered exactly once.

- [x] **Step 2: Run `--workspace-digest` to verify failure**

Run: `App/scripts/apptest.sh --workspace-digest`
Expected: FAIL (missing `HistoryModel` digest methods/callbacks)

- [x] **Step 3: Implement async digest bridge methods and callbacks in `App/Sources/LmuxUI/History.swift`**

Reuse a private `ensureIndex(box:db:root:archive:codex:)` on `HistoryModel.queue`. Implement the async bridge via checked continuations. Log SQLite failures and make rejected writes observable to the coordinator. Drain committed invalidations with one queue-owned cursor after hide, Trash, rewind, helper or direct refresh, and `resume`/archive restore. Drain after errors as well because an earlier transaction may have committed. Deliver events on the main actor before `onDidRefresh` starts another pass.

- [x] **Step 3a: Connect the existing rewind entry point in `App/Sources/LmuxUI/Rewind.swift`**

Prepare suppression before the earliest key that can remove a turn. Cover interrupt Esc when the latest unanswered turn can be taken back (even when the requested target is older), the first Return on a rewind-list row which can restore immediately without a checkpoint, and the final confirmation when shown. Keep the affected boundary conservative through the flow and preserve last-moment screen and focus checks after every async prepare. Abort via the existing rewind failure path if suppression cannot be recorded for a tracked source. Clear only the matching attempt when it is known that no mutation-capable key took effect. When the result is ambiguous, retain suppression until transcript evidence resolves it. Task 11 covers all three paths with fake Claude.

- [x] **Step 4: Run `--workspace-digest` and `--history-isolation` to verify pass**

Run: `App/scripts/apptest.sh --workspace-digest && App/scripts/apptest.sh --history-isolation`
Expected: PASS

- [x] **Step 5: Commit**

```bash
git add App/Sources/LmuxUI/History.swift App/Sources/LmuxUI/Rewind.swift App/Sources/lmux-apptest/WorkspaceDigestTests.swift
git commit -m "feat(history): expose thread-safe async workspace digest bridge on HistoryModel"
```

---

### Task 4: `WorkspaceDigestCoordinator` Background Incremental Scheduler

**Files:**
- Create: `App/Sources/LmuxUI/WorkspaceDigestCoordinator.swift`
- Test: `App/Sources/lmux-apptest/WorkspaceDigestTests.swift`

**Interfaces:**
- Consumes: `HistoryModel` async bridge (Task 3), `LocalDigestModel` (Task 2)
- Produces:
  - `public actor WorkspaceDigestCoordinator`
  - `init(history: HistoryModel, model: any LocalDigestModel, isAppActive: @MainActor @Sendable @escaping () -> Bool = { true }, onDigestUpdated: @MainActor @Sendable @escaping (String) -> Void)`
  - `func start(intervalSeconds: TimeInterval = 120)`
  - `func stop() async` rejects new inference and waits for admitted DB writes to drain before returning.
  - `func triggerNow()`
  - `func runOnePass(now: Date = Date()) async -> Bool`

- [x] **Step 1: Add failing behavior tests in `App/Sources/lmux-apptest/WorkspaceDigestTests.swift`**

Using a deterministic mock `LocalDigestModel`:
1. Happy path: `runOnePass()` summarizes pending turns into a chunk, updates 3h workspace overview, fires `onDigestUpdated(canonicalCwd)`, and a second `runOnePass()` returns `false` without re-invoking the model.
2. Cross-`/clear`: Two sessions in the same `cwd` produce sequential chunks and combined overview; a session in a different `cwd` does not mix in.
3. Error handling & partial failure:
   - Chunk stage unavailable / throws timeout / returns malformed text (`"{}"`) → skips writing chunk & overview, records poison-pill cooldown key `(sessionID, startTurn, endTurn)` so subsequent passes don't starve newer batches.
   - Overview stage fails/returns malformed text after chunk succeeded → chunk remains persisted, existing overview is NOT corrupted, and `onDigestUpdated(batch.cwd)` still fires.
4. Mid-inference privacy race: session hidden while `summarizeChunk` is suspended → `saveDigestChunk` returns `false`, skipping overview write and `onDigestUpdated`.
5. Suspend overview inference and purge or hide a contributing session. Resume inference and assert the rejected result leaves no stale overview.
6. While inference is paused, a cache read on `HistoryModel.queue` completes. Overlap timer and refresh triggers with the paused pass and assert maximum concurrent inference of one, no duplicate persisted chunk, and no write after stop. Seed four failed batches followed by a usable batch and assert it runs before their cooldown expires.
7. Stop while a write is queued behind controlled History work. Assert stop completes after any admitted write and no later result enqueues another write or publishes a callback. Verify a timed-out model that ignores cancellation keeps its inference slot until exit.
8. Start with an inactive app, assert no model calls or writes, then activate and tick to persist a chunk. Restart from recent chunks and no pending turns. In separate cases use a missing, expired and lagging overview, including a previous failed overview after a successful chunk save. Assert the retry invokes only overview inference and publishes its new result.

- [x] **Step 2: Run `--workspace-digest` to verify failure**

Run: `App/scripts/apptest.sh --workspace-digest`
Expected: FAIL (`WorkspaceDigestCoordinator` not defined)

- [x] **Step 3: Implement `App/Sources/LmuxUI/WorkspaceDigestCoordinator.swift`**

Implement single serial `actor` (<= 220 lines):
1. Acquire the one-pass flag before any suspension and clear it on exit. Coalesce timer and refresh triggers while a pass runs and guard availability and foreground state. On stop, reject new work, cancel the timer and active pass, and drain admitted database saves before returning. Reject callback publication and further save admission from a stopped run using a run generation. Keep the underlying inference slot occupied per Task 2 even when a cancelled pass has returned.
2. Pass unexpired cooldown keys to pending-batch selection so excluded rows are skipped before the candidate limit. Key cooldown by session, source generation and turn range, and expire entries after ten minutes.
3. Summarize and sanitize the chunk outside `HistoryModel.queue`. On invalid output or failure, log and record its cooldown. Persist via `saveDigestChunk(batch:summary:now:)` and skip this batch's overview on a rejected write.
4. Query `pendingWorkspaceOverviews` on later ticks even when no pending batch is found. Exclude workspaces in overview cooldown before limiting candidates, and key cooldown by cwd and source revision so an updated input set is independently eligible. After a new chunk, try its cwd through the same snapshot contract. Bound the prompt and save using the captured revision and actual input expiry against the current clock. On failure keep the last readable overview and mark the input revision eligible for retry after cooldown.
5. Notify `onDigestUpdated` for committed chunks or overviews only. Verify the model callback cannot publish a stale read after removal or stop.

- [x] **Step 4: Run `--workspace-digest` to verify pass**

Run: `App/scripts/apptest.sh --workspace-digest`
Expected: PASS

- [x] **Step 5: Commit**

```bash
git add App/Sources/LmuxUI/WorkspaceDigestCoordinator.swift App/Sources/lmux-apptest/WorkspaceDigestTests.swift
git commit -m "feat(ui): add WorkspaceDigestCoordinator serial background digest scheduler"
```

---

### Task 5: `InspectorDigestView` SwiftUI View & Display State Logic

**Files:**
- Create: `App/Sources/LmuxUI/InspectorDigestView.swift`
- Test: `App/Sources/lmux-apptest/WorkspaceDigestTests.swift`

**Interfaces:**
- Consumes: `WorkspaceDigestSnapshot`, `WorkspaceDigestChunk` (Task 1), `LocalDigestAvailability` (Task 2), `LmuxTokens`
- Produces:
  - `public struct InspectorDigestView: View`
  - `public enum DisplayState: Equatable { case content(overview: String?, chunks: [WorkspaceDigestChunk]), empty, unavailable(title: String, detail: String) }`
  - `public static func displayState(for snapshot: WorkspaceDigestSnapshot?, availability: LocalDigestAvailability) -> DisplayState`

- [x] **Step 1: Add failing behavior tests in `App/Sources/lmux-apptest/WorkspaceDigestTests.swift`**

Test `InspectorDigestView.displayState(for:availability:)`:
1. Snapshot with overview + chunks → `.content` (even when `availability == .modelNotReady`, cached content still renders).
2. Snapshot with `overview == nil` and non-empty `chunks` (post-invalidation state) → `.content(overview: nil, chunks: ...)`.
3. Empty snapshot + `.available` → `.empty`.
4. Empty snapshot + `.unsupportedOS`, `.appleIntelligenceNotEnabled`, `.modelNotReady`, and `.unavailable("reason")` → `.unavailable(title:detail:)` with clear zh-TW message.

- [x] **Step 2: Run `--workspace-digest` to verify failure**

Run: `App/scripts/apptest.sh --workspace-digest`
Expected: FAIL (`InspectorDigestView` not defined)

- [x] **Step 3: Implement `App/Sources/LmuxUI/InspectorDigestView.swift`**

Follow `InspectorTraceView` / `InspectorDocumentsView` Liquid Glass card styling (`T.Colors.glassCard`, `T.Colors.glassBorder`, `T.Colors.textPrimary/Secondary/Tertiary`, <= 220 lines):
- Top section (when `overview` non-empty): **工作區脈絡總結** card with `sparkles` icon, 2-sentence overview text, and formatted updated time.
- Bottom section (when `chunks` non-empty): **最近 3 小時時間軸** vertical list of **對話脈絡小塊** cards with `HH:mm–HH:mm` time range pill and summary text.
- Empty / unavailable states: centered icon + title + concise zh-TW explanation (never blocks main thread, never shows alert).

- [x] **Step 4: Run `--workspace-digest` to verify pass**

Run: `App/scripts/apptest.sh --workspace-digest`
Expected: PASS

- [x] **Step 5: Commit**

```bash
git add App/Sources/LmuxUI/InspectorDigestView.swift App/Sources/lmux-apptest/WorkspaceDigestTests.swift
git commit -m "feat(ui): add InspectorDigestView for workspace overview and 3h timeline"
```

---

### Task 6: Extend `AskSessionContext`, `AskContextBuilder` & `AskControl` with Cached Digest

**Files:**
- Modify: `App/Sources/LmuxUI/AskSessionStore.swift:67-110`
- Modify: `App/Sources/LmuxUI/AskContextBuilder.swift:1-45`
- Modify: `App/Sources/LmuxUI/AskControl.swift:265-285`
- Test: `App/Sources/lmux-apptest/WorkspaceDigestTests.swift`

**Interfaces:**
- Consumes: `WorkspaceDigestSnapshot`, `WorkspaceDigestChunk` (Task 1), `HistoryModel.recentWorkspaceDigest` (Task 3)
- Produces:
  - `AskSessionContext.workspaceOverview: String?`
  - `AskSessionContext.recentDigestChunks: [WorkspaceDigestChunk]`
  - `AskContextBuilder.applyingWorkspaceDigest(_:availability:to:) -> AskSessionContext`, plus a legacy builder taking a captured source and a source-eligibility check.
  - An Ask source value with immutable pane ID, session/transcript identity, path and canonical cwd. Define injectable closures for cache loading, availability and source eligibility, and a pending-session invalidation operation. Task 8 supplies production dependencies.

- [x] **Step 1: Add failing behavior tests in `App/Sources/lmux-apptest/WorkspaceDigestTests.swift`**

Test:
1. An available model and valid nonblank overview enable the digest section. An unavailable model with a seeded cache, or an available model with only chunks, falls back to the original transcript context.
2. `AskSessionContext.isEmpty` returns `false` when only `workspaceOverview` is non-empty OR only `recentDigestChunks` is non-empty, and `true` when all fields (including whitespace-only overview) are empty.
3. Use injected loaders to simulate workspace A selected while pane B issues the Ask, and assert only B's digest is used. Pause the injected legacy enrichment and assert it can neither delay a warm digest nor restore one cleared from an open or queued Ask. Task 8 tests the same behavior with production wiring.

- [x] **Step 2: Run `--workspace-digest` to verify failure**

Run: `App/scripts/apptest.sh --workspace-digest`
Expected: FAIL (missing `workspaceOverview` / `recentDigestChunks` on `AskSessionContext`)

- [x] **Step 3: Update `AskSessionStore.swift`, `AskContextBuilder.swift`, and `AskControl.swift`**

1. `AskSessionStore.swift`: add `public var workspaceOverview: String? = nil` and `public var recentDigestChunks: [WorkspaceDigestChunk] = []` to `AskSessionContext`; update `isEmpty` to check `(workspaceOverview?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) && recentDigestChunks.isEmpty`.
2. `AskContextBuilder.swift`: add a synchronous digest projection that copies the trimmed overview and timeline only for `.available` and a valid nonblank overview. Keep legacy extraction independent.
3. Capture the immutable Ask source from the pane when the Ask is created. Keep source-specific legacy extraction and digest projection independently testable with injected loaders. Separate cache publication from transcript/Git/ref enrichment and have legacy enrichment merge only its own fields into the latest context. Task 8 wires the asynchronous production loading path.
4. In `AskSessionStore.swift`, invalidate open and queued sessions by source identity and affected cwd. Clear all materialized transcript-derived fields such as title, initial goal, recent turns and transcript-derived file lists for affected sources. Clear digest fields for affected cwds. Increment load generations before restarting reads. Match the captured identity and generation on every completion. Check source eligibility against the current History visibility and effective rewind boundary for both in-flight and newly created Asks. Permit eligible visible, unindexed transcripts so the normal legacy fallback still works. Test a pre-populated Ask and a fresh Ask with a hidden or rewound transcript whose old bytes remain on disk.

- [x] **Step 4: Run `--workspace-digest` and `--inspector-ask` to verify pass**

Run: `App/scripts/apptest.sh --workspace-digest && App/scripts/apptest.sh --inspector-ask`
Expected: PASS

- [x] **Step 5: Commit**

```bash
git add App/Sources/LmuxUI/AskSessionStore.swift App/Sources/LmuxUI/AskContextBuilder.swift App/Sources/LmuxUI/AskControl.swift App/Sources/lmux-apptest/WorkspaceDigestTests.swift
git commit -m "feat(ask): pass cached workspace digest into AskSessionContext with zero latency"
```

---

### Task 7: Render Workspace Overview & Expandable Timeline in `AskContextCardView`

**Files:**
- Modify: `App/Sources/LmuxUI/InspectorAskCards.swift:20-130`
- Test: `App/Sources/lmux-apptest/WorkspaceDigestTests.swift`

**Interfaces:**
- Consumes: `AskSessionContext.workspaceOverview`, `AskSessionContext.recentDigestChunks` (Task 6)
- Produces:
  - `AskContextCardView` displaying **工作區脈絡總結** at the top of `expandedDetails(_:)` + default-collapsed disclosure `"最近 3 小時時間軸（N）"` expanding `recentDigestChunks`; completely hidden when both are empty/nil (preserving exact legacy zero-token UI).

- [x] **Step 1: Add failing behavior tests in `App/Sources/lmux-apptest/WorkspaceDigestTests.swift`**

Test:
1. `AskContextCardView.hasVisibleContent` returns `true` for overview-only context and chunks-only context, and `false` for empty context.
2. Rendering `AskContextCardView` via `NSHostingView` with overview + chunks displays the overview text and `"最近 3 小時時間軸（N）"` toggle button (default collapsed), and when overview + chunks are nil/empty, renders legacy fields without the digest section.

- [x] **Step 2: Run `--workspace-digest` to verify failure**

Run: `App/scripts/apptest.sh --workspace-digest`
Expected: FAIL (digest section not rendered in `AskContextCardView`)

- [x] **Step 3: Update `App/Sources/LmuxUI/InspectorAskCards.swift`**

Add `@State private var isTimelineExpanded = false`. At the top of `expandedDetails(_ ctx: AskSessionContext)`:
- If `let overview = ctx.workspaceOverview, !overview.isEmpty`, render a highlighted overview block (`sparkles` icon + `"工作區脈絡總結"` + `overview`).
- If `!ctx.recentDigestChunks.isEmpty`, render a compact disclosure button (`chevron.right` / `chevron.down` + `"最近 3 小時時間軸（\(ctx.recentDigestChunks.count)）"`, accessibilityIdentifier `"ask-digest-timeline-toggle"`) that reveals the chronological chunk list when toggled.
- When both are absent/empty, render nothing extra so legacy fallback UI is unchanged.

- [x] **Step 4: Run `--workspace-digest` and `--inspector-ask` to verify pass**

Run: `App/scripts/apptest.sh --workspace-digest && App/scripts/apptest.sh --inspector-ask`
Expected: PASS

- [x] **Step 5: Commit**

```bash
git add App/Sources/LmuxUI/InspectorAskCards.swift App/Sources/lmux-apptest/WorkspaceDigestTests.swift
git commit -m "feat(ask): render workspace overview and expandable 3h timeline in AskContextCardView"
```

---

### Task 8: Wire `WorkspaceDigestCoordinator` & `AppModel.workspaceDigest` Lifecycle in `Controller`

**Files:**
- Modify: `App/Sources/LmuxUI/Model.swift:900-925`
- Modify: `App/Sources/LmuxUI/Controller.swift` (init, workspace selection, teardown)
- Modify: `App/Sources/LmuxUI/AskControl.swift` (connect the production loaders from Task 6)
- Modify: `App/Sources/lmux-apptest/RealWindow.swift` (explicit unavailable model injection)
- Test: `App/Sources/lmux-apptest/WorkspaceDigestTests.swift`

**Interfaces:**
- Consumes: `WorkspaceDigestCoordinator` (Task 4), `HistoryModel` (Task 3), `LocalDigestModel` (Task 2), and pending Ask cache operations (Task 6)
- Produces:
  - `AppModel.workspaceDigest: WorkspaceDigestSnapshot?`
  - `AppModel.digestAvailability: LocalDigestAvailability`
  - `Controller.digestCoordinator: WorkspaceDigestCoordinator`
  - `Controller.reloadWorkspaceDigest(for cwd: String?)` (asynchronous cached read updating `model.workspaceDigest` & refreshing `model.digestAvailability`, guarding against stale workspace switches)

- [x] **Step 1: Add failing integration tests in `App/Sources/lmux-apptest/WorkspaceDigestTests.swift`**

Test:
1. Verify headless apptest and the bundled-app headless benchmark select the unavailable model by default. The real-window fixture explicitly passes the unavailable model. An injected mock uses a foreground override.
2. Start with fixture transcripts and no `sessions.db`. Normal Controller startup indexes without opening History, and the first refresh triggers the coordinator.
3. Verify initial cache restore, refresh after a write, and key changes on workspace selection, same-workspace pane focus and `cd`. Simulate A→B→A reads completing out of order and assert an old result never overwrites the current snapshot.
4. Hide a source while a read is suspended and verify Inspector plus open and queued Ask sessions stay clear after the stale callback. Advance a fake clock past expiry with no new inference and verify both surfaces drop expired content.
5. Start without a DB and with the model initially not ready. Switch to available without opening History and assert indexing starts once and enables digest production.
6. Seed a saved workspace and a valid persisted digest, then pause the startup indexing helper. Assert the cached digest is published before helper completion. Separately hold a cache result across its expiry and assert neither Inspector nor queued Ask activation displays that result, even briefly.

- [x] **Step 2: Run `--workspace-digest` to verify failure**

Run: `App/scripts/apptest.sh --workspace-digest`
Expected: FAIL (`workspaceDigest` / `digestCoordinator` not wired)

- [x] **Step 3: Wire Controller lifecycle and production Ask loading**

1. `Model.swift`: add `public var workspaceDigest: WorkspaceDigestSnapshot?` and `public var digestAvailability: LocalDigestAvailability = .unsupportedOS` on `AppModel`.
2. `Controller.swift`:
   - Accept injectable model and foreground-state closure. An explicit model wins. Otherwise use the unavailable model for headless controllers, including the production binary's `LMUX_HEADLESS=1` path, and guard Apple Intelligence creation with both compile-time and runtime availability. Pass the unavailable model explicitly in the non-headless apptest real-window initializer.
   - Install callbacks before starting History. For an existing DB, enqueue and publish the initial restored-workspace cache read before launching the helper that occupies the serial History queue. With no DB, preserve lazy History while the model is unavailable. On first or subsequent transition to `.available`, call the idempotent `history.start()` and trigger scheduling after refresh. Check availability on activation and periodic ticks even while unavailable. Start the coordinator at startup and arrange the shutdown path to await its stop barrier before completion.
   - Wire `onDidRefresh` to trigger a pass. Route `onDidInvalidateDigest` batches to Inspector and Task 6's pending Ask invalidation. Clear affected content before reloading, including when reindex committed before an error. Use an expiry wakeup to clear visible expired data before awaiting SQLite. Recheck expiry when an async result is applied and when a queued Ask becomes active.
   - Resolve the focused pane cwd on restore, `select`, `activePaneDidChange` and `paneDidChangeDirectory`. Clear the displayed value immediately when the key changes, increment the request generation, and check both key and generation after reading.
   - Serve warm valid snapshots without waiting for a History helper or legacy Ask enrichment. Publish a cold SQLite read asynchronously. Keep retained snapshots scoped to the current Inspector and pending Ask cwds.
3. `AskControl.swift`: inject cache, availability and source-eligibility loaders from the Controller/History runtime. Check the captured session/path and effective branch before applying raw context, including on a newly opened Ask. Verify expired, stale-generation or suppressed raw and digest results cannot merge into an existing session.

- [x] **Step 4: Run `--workspace-digest` to verify pass**

Run: `App/scripts/apptest.sh --workspace-digest`
Expected: PASS

- [x] **Step 5: Commit**

```bash
git add App/Sources/LmuxUI/{Model,Controller,AskControl}.swift App/Sources/lmux-apptest/{WorkspaceDigestTests,RealWindow}.swift
git commit -m "feat(ui): wire WorkspaceDigestCoordinator lifecycle and AppModel.workspaceDigest"
```

---

### Task 9: Replace `InspectorTab.diff` with `.digest`, Remove `InspectorDiffView`, Clean Up `includeHunks` & Make Footer Git Stats Read-Only

**Files:**
- Modify: `App/Sources/LmuxUI/Model.swift:861-868`
- Modify: `App/Sources/LmuxUI/RightInspectorView.swift:65-210,315-365`
- Modify: `App/Sources/LmuxUI/WindowFooterView.swift:415-455`
- Modify: `App/Sources/LmuxUI/Controller.swift` (remove `model.inspectorTab == .diff` `includeHunks` checks)
- Modify: `App/Sources/LmuxUI/Agent.swift:340-355` (remove `model.inspectorTab == .diff` `includeHunks` check)
- Modify: `App/Sources/LmuxUI/AskControl.swift:164` (retire the Diff refresh helper call)
- Delete: `App/Sources/LmuxUI/InspectorDiffView.swift`

**Interfaces:**
- Consumes: `InspectorDigestView` (Task 5), `AppModel.workspaceDigest` & `digestAvailability` (Task 8)
- Produces:
  - `InspectorTab.digest` replacing `InspectorTab.diff`
  - `RightInspectorView.visibleTabs(hasAsk:)` returning `[.ask (if hasAsk), .preview, .documents, .digest, .trace, .terminal]`
  - `RightInspectorView.tabLabel(.digest, compact:)` returning `compact ? "脈絡" : "脈絡摘要"`, `iconName(.digest)` returning `"sparkles"`
  - Read-only Git status view in `WindowFooterView` pinned with `accessibilityIdentifier("footer-git-button")` (no click navigation, no button hover highlight)

- [x] **Step 1: Perform atomic `.diff` → `.digest` swap across `LmuxUI`**

1. `Model.swift`: replace `case diff` with `case digest` in `InspectorTab`.
2. `RightInspectorView.swift`: replace `DiffContent`/`diffContent` with `DigestContent`/`digestContent`; update `visibleTabs`, `tabLabel`, `iconName(.digest)` → `"sparkles"`, `body` switch, `nonAskFallbackContent`, and `RightInspectorHostView` to render `InspectorDigestView(snapshot: model.workspaceDigest, availability: model.digestAvailability)`.
3. `WindowFooterView.swift`: replace both compact and wide Git `Button { onInspectTab?(.diff) }` with non-interactive display views preserving branch icon, branch name, `+adds -dels` styling, `.help(gitLabel)`, and `accessibilityIdentifier("footer-git-button")`.
4. In `Controller.swift` and `Agent.swift`, keep summary refresh and watch the active worktree with `includeHunks: false`. Remove `refreshDiffHunksIfVisible` and all callers, including `AskControl.swift`. Preserve standalone `GitDiffService` hunk support and Ask Git Diff refs.
5. Delete `App/Sources/LmuxUI/InspectorDiffView.swift`.

- [x] **Step 2: Verify the Inspector migration**

Run `swift build --package-path App --target LmuxUI`, then `rg -n 'InspectorDiffView|refreshDiffHunksIfVisible|inspectorTab[[:space:]]*==[[:space:]]*[.]diff|onInspectTab[?][(][.]diff[)]' App/Sources/LmuxUI -g '*.swift'`. Expect a successful build and ripgrep exit 1 with no matches.

- [x] **Step 3: Stage the tab swap for a joint commit with Task 10**

```bash
git add App/Sources/LmuxUI/{Model,RightInspectorView,WindowFooterView,Controller,Agent,AskControl,InspectorDiffView}.swift
```

---

### Task 10: Migrate Existing `lmux-apptest` Suites from `.diff` to `.digest`

**Files:**
- Modify: `App/Sources/lmux-apptest/PreviewInteractions.swift:125-135,515-525`
- Modify: `App/Sources/lmux-apptest/AgentHUDUITests.swift:250-265`
- Modify: `App/Sources/lmux-apptest/LiquidGlassTelemetryTests.swift:195-210,980-995,1140-1170,1710-1725`
- Modify: `App/Sources/lmux-apptest/InspectorAskTests.swift:1280-1345,1668-1678,1785-1795,1915-1935,2015-2070`
- Modify: `App/Sources/lmux-apptest/LiquidGlassWorkbenchTests.swift:675-965`

**Interfaces:**
- Consumes: `InspectorTab.digest` & read-only `footer-git-button` (Task 9)
- Produces: All 5 migrated `lmux-apptest` files compiling and passing, plus legacy `"inspectorTab": "diff"` → `.preview` decode fallback coverage.

- [x] **Step 1: Migrate `.diff` references across the 5 existing `lmux-apptest` files**

1. `PreviewInteractions.swift` & `AgentHUDUITests.swift`: replace `.diff` tab switch with `.digest`.
2. `LiquidGlassTelemetryTests.swift`: remove `InspectorDiffView.displayState` / `InspectorDiffView.resolvePreviewURL` assertions (superseded by `InspectorDigestView.displayState` in Task 5); update persistence restore check to `.digest` AND add explicit test that legacy JSON `"inspectorTab": "diff"` decodes safely as `.preview`.
   Update the external-save test around line 1717 to assert refreshed exact Git totals and no loaded hunks in the Controller snapshot after opening Digest. Retain standalone hunk coverage and Ask diff references.
3. `InspectorAskTests.swift`: update `visibleTabs` expectations to include `.digest` instead of `.diff`; replace `.diff` save/restore assertions with `.digest`; remove F5 `.diff` `includeHunks` test.
4. `LiquidGlassWorkbenchTests.swift`: replace `.diff` tab switching/restore checks with `.digest`; update `footer-git-button` check to verify Git branch and `+adds -dels` text remain rendered while clicking does NOT switch `model.inspectorTab` or open Diff.

- [x] **Step 2: Run all migrated `lmux-apptest` suites**

Run:
```bash
App/scripts/apptest.sh --liquid-glass-telemetry
App/scripts/apptest.sh --liquid-glass-workbench
App/scripts/apptest.sh --liquid-glass-restore
App/scripts/apptest.sh --liquid-glass
App/scripts/apptest.sh --preview
App/scripts/apptest.sh --inspector-ask
App/scripts/apptest.sh --statusline
```
Expected: ALL PASS (0 failures)

- [x] **Step 3: Commit**

```bash
git add App/Sources/lmux-apptest/PreviewInteractions.swift App/Sources/lmux-apptest/AgentHUDUITests.swift App/Sources/lmux-apptest/LiquidGlassTelemetryTests.swift App/Sources/lmux-apptest/InspectorAskTests.swift App/Sources/lmux-apptest/LiquidGlassWorkbenchTests.swift
git commit -m "feat(ui): replace Inspector Diff with Digest and migrate app tests"
```

---

### Task 11: Cross-Boundary E2E Coverage, Feature Traceability, Full Test Suite & Manual UX Verification

**Files:**
- Modify: `App/Sources/lmux-apptest/WorkspaceDigestTests.swift`
- Extend: `App/Sources/lmux-apptest/InspectorAskTests.swift` (terminal CLI to mounted Inspector)
- Extend: `App/Sources/lmux-apptest/P2Tests.swift` (existing fake-Claude Remove harness)
- Extend: `App/Sources/lmux-apptest/LiquidGlassWorkbenchTests.swift` (sidebar workspace switch)
- Modify: `beat/changes/ask-context-ai-digest/features/ask-context-ai-digest.feature`
- Modify: `beat/changes/ask-context-ai-digest/features/liquid-glass-app.feature`

**Interfaces:**
- Consumes: All tasks 1–10
- Produces: Complete E2E coverage for Inspector Digest, Ask panel overview + expandable timeline, and privacy cleanup; `# @covered-by:` traceability annotations; full passing test suite; manual Light/Dark UX verification.

- [x] **Step 1: Add cross-boundary E2E tests in `App/Sources/lmux-apptest/WorkspaceDigestTests.swift`**

Verify with real `Controller` + `RightInspectorHostView` + `AskContextCardView` + pre-seeded `sessions.db`:
1. Seed two Git workspaces with distinct digest, footer, titlebar and preview content. Drive sidebar selection and assert the mounted Inspector shows the selected workspace's overview and timeline with zero model calls. Verify both tab labels and absence of the retired tab.
2. Extend the terminal `lmux ask` CLI test. With background model inference suspended, open a real Ask and assert warm overview and the default-collapsed timeline appear without an additional model call. Click to reveal the timeline. With unavailable-with-cache and chunks-only cases, assert a real legacy transcript retains its original fields with no digest section.
3. Extend the fake-Claude harness with an isolated seeded controller so the shared History laziness test remains valid. Exercise final checkpoint confirmation, no-checkpoint list Return and interrupt Esc with an unanswered latest turn, including an attempt aimed at an older turn. Assert Inspector and pre-populated open and queued Ask sessions drop removed text before the source is rewritten, and a fresh Ask or late completion cannot restore raw or generated text. Cover definite no-send and ambiguous outcomes. Also cover hide and Trash through the production History API and purge and rewrite at the Core boundary.

- [x] **Step 2: Annotate scenario coverage and run the full suite**

Add exact test-side `@feature` and `@scenario` annotations and matching `# @covered-by:` paths. Retain mappings for unchanged scenarios. Run `App/scripts/apptest.sh --workspace-digest`, `App/scripts/apptest.sh --rewind`, then `scripts/test-local.sh`. Expect all to pass and the default App suite to report the digest cases.

Implementation checks passed across two runs of the same code. The full run used an isolated temporary directory and passed the bundle, default App suite (including all 75 digest checks), simulated IME, idle and performance stages. Its legacy hook install fixture failed under that temporary directory. A `scripts/test-local.sh --core-only` rerun with the system temporary directory passed Core and hook latency. The focused digest, rewind and history isolation runs also passed.

- [x] **Step 3: Manual UX visual verification (Light & Dark themes)**

Launch built app and verify:
- `InspectorDigestView` in **High-Key Crystal (Light)** and **Obsidian Midnight (Dark)** across `.content`, `.empty`, and `.unavailable` states, and compact (`脈絡`) vs wide (`脈絡摘要`) Inspector widths.
- `AskContextCardView` overview card + collapsed/expanded `"最近 3 小時時間軸（N）"` and empty fallback.
- `WindowFooterView` Git stats render cleanly with non-interactive appearance (no hover highlight or click navigation).

- [x] **Step 4: Commit**

```bash
git add App/Sources/lmux-apptest/{WorkspaceDigestTests,InspectorAskTests,P2Tests,LiquidGlassWorkbenchTests}.swift beat/changes/ask-context-ai-digest/features/{ask-context-ai-digest,liquid-glass-app}.feature
git commit -m "test(digest): add cross-boundary E2E tests and feature traceability annotations"
```
