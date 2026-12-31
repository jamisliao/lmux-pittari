import AppKit
import Darwin
import LmuxHooks
import LmuxTerminal
import LmuxTranscript
import os
import UserNotifications

private let hookLog = Logger(subsystem: "dev.lmux.app", category: "hooks")

// Agent awareness (R13-R15): hook events -> PaneAgent per pane -> sidebar,
// ring, unread, and the single notification path.

/// Non-blocking kqueue probe for `execve` on a pid so cached foreground argv cannot race async dispatch.
final class ProcExecProbe {
    private var fd: Int32

    init?(pid: pid_t) {
        let q = kqueue()
        guard q >= 0 else { return nil }
        var ch = kevent64_s(ident: UInt64(pid), filter: Int16(EVFILT_PROC),
                            flags: UInt16(EV_ADD | EV_ONESHOT),
                            fflags: UInt32(NOTE_EXEC), data: 0, udata: 0, ext: (0, 0))
        guard kevent64(q, &ch, 1, nil, 0, 0, nil) == 0 else {
            close(q)
            return nil
        }
        self.fd = q
    }

    deinit {
        if fd >= 0 { close(fd) }
    }

    func didExec() -> Bool {
        guard fd >= 0 else { return false }
        var ev = kevent64_s()
        var ts = timespec(tv_sec: 0, tv_nsec: 0)
        return kevent64(fd, nil, 0, &ev, 1, 0, &ts) > 0
    }
}

extension LmuxController {
    func startHookServer() {
        let server = HookSocketServer(path: paths.hookSocket, onEvent: { [weak self] event in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.handleSocketHook(event) } }
        }, onStatusLine: { [weak self] message in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.handleStatusLine(message) } }
        }, onError: { msg in
            // Sizes and parse errors only (HookSocketServer never puts line content in `msg`).
            hookLog.error("hook socket: \(msg, privacy: .private)")
        })
        do {
            try server.start()
            hookServer = server
        } catch {
            NSLog("lmux: hook server not started (%@): agent state disabled", "\(error)")
        }
    }

    /// An event from the hook socket: handled only when it carries the token of the pane it
    /// names (lmux-hook sends the pane's LMUX_PANE_NONCE). Anything else is dropped unread.
    /// A closed pane's token (with that pane's id) still counts for Codex's shared app-server,
    /// which keeps the environment of the codex that started it: its events go by session only.
    func handleSocketHook(_ e: HookEvent) {
        guard let token = e.paneToken else { return dropSocketHook(e) }
        if let pane = pane(token: token), pane.id == e.paneID {
            if e.scopedVerification != nil { return receiveClaudeMigrationVerification(e, from: pane) }
            return handleHook(e)
        }
        guard e.agent == .codex, retiredPaneTokens.contains(where: { $0.token == token && $0.paneID == e.paneID }),
              runsOnSharedCodexServer(e) else { return dropSocketHook(e) }
        hookTap?(e)
        routeSharedCodex(e)
    }

    private func dropSocketHook(_ e: HookEvent) {
        hookLog.notice("hook event dropped: no valid pane token (kind \(e.kind.rawValue, privacy: .private))")
    }

    func handleStatusLine(_ message: StatusLineMessage) {
        guard let pane = pane(token: message.token), pane.id == message.paneID,
              pane.agentKind == .claude, pane.codexReport == nil,
              let sessionID = message.payload.sessionID, !sessionID.isEmpty,
              sessionID == pane.claudeSessionID,
              let boundAt = pane.statusLineBoundAtNanos,
              message.sentAtNanos >= boundAt else { return }
        if let pgid = message.origin?.pgid,
           isNestedClaude(pane, pgid: pgid, ancestorGroups: message.origin?.ancestorGroups ?? []) == true {
            return
        }
        model.telemetryStore?.recordStatusLine(message, boundAtNanos: boundAt)
    }

    /// One hook event for the pane named by its LMUX_PANE_ID.
    public func handleHook(_ event: HookEvent) {
        hookTap?(event)
        if event.agent == .codex, runsOnSharedCodexServer(event) { routeSharedCodex(event); return }
        guard let pane = pane(id: event.paneID) else { return }
        handleHook(event, on: pane)
    }

    func handleHook(_ event: HookEvent, on pane: Pane, matchedOSCTurn: UUID? = nil, sharedCodexDelivery: Bool = false) {
        let e = codexRunnerAsCodex(pane, event)
        if e.agent == .claude { heardHook(pane) }  // (the hooks hint is about Claude Code's hooks)
        if e.agent == .codex { pane.ranCodex = true }
        if isInvalidatedNativeHook(pane, e) || conflictsWithNativeOwner(pane, e) { return }
        guard acceptHook(pane, e) else {
            log("hook ignored: \(e.name) session=\(e.sessionID ?? "-") pid=\(e.claudePID ?? 0) pane=\(pane.claudeSessionID ?? "-")")
            return
        }
        // A delayed startup can predate the current binding or Clear Status, even after a session switch.
        if e.agent == .claude, !e.isSubagent, e.kind == .sessionStart,
           let sessionID = e.sessionID, !sessionID.isEmpty,
           (e.source != "compact" || sessionID != pane.claudeSessionID),
           let sentAt = e.sentAtNanos, sentAt > 0,
           let boundAt = pane.statusLineBoundAtNanos, sentAt < boundAt { return }
        // Connections can deliver work from a turn the user already cleared or interrupted.
        let clearedAt = pane.hudClearedAt ?? .distantPast
        switch (e.agent, e.kind) {
        case (.claude, _), (.agy, _):
            break  // Native and hook fallback share the raw clock cutoff above.
        case (_, .subagentStart), (_, .preToolUse), (_, .postToolUse), (_, .postToolUseFailure), (_, .permissionRequest):
            if hudEventTime(e) <= max(clearedAt, pane.hudInterruptedAt ?? .distantPast) { return }
        case (_, .subagentStop):
            if hudEventTime(e) <= clearedAt { return }
        default:
            break
        }
        // An interrupt for the previous turn cannot stop a newer hook-driven turn.
        if !(e.agent == .codex && pane.codexReport != nil), !e.isSubagent, e.kind == .interrupt,
           let activity = pane.hudActivity, hudEventTime(e) < activity.startedAt { return }
        if let app = pane.programApp {
            if Self.nativeProgramAgent(app) == nil {
                forgetProgramReport(pane)
            } else if pane.programGroup != pane.foregroundPID {
                programMayBeGone(pane)
            } else if Self.nativeProgramAgent(app) != e.agent {
                forgetProgramReport(pane)
            }
        }
        if !e.isSubagent, let group = e.claudePGID, group != pane.foregroundPID,
           group == pane.departedNativeGroup {
            // An old session can clean up after exit, but cannot clean up its successor.
            if e.kind != .sessionEnd || pane.programApp != nil { return }
        }
        if e.agent == .codex {
            codexHookEvents += 1
            // Codex asks the user only after a moment it isn't approved some other way (auto
            // review, a rule): the same agent going on meanwhile (or the turn ending) means it
            // was approved without the user. Subagents working in parallel don't count.
            if let pending = codexPermissionWork[pane.id],
               pending.agent == (e.agentID ?? "") || [.stop, .interrupt, .userPromptSubmit, .sessionStart, .sessionEnd].contains(e.kind) {
                pending.work.cancel()
                codexPermissionWork[pane.id] = nil
            }
            if e.kind == .permissionRequest, pane.codexReport == nil {
                // Never "needs input" when Codex isn't asking (approvals bypassed).
                guard !["bypassPermissions", "dontAsk"].contains(e.permissionMode ?? "") else { return }
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.codexPermissionWork.removeValue(forKey: e.paneID) != nil,
                              let pane = self.pane(id: e.paneID) else { return }
                        self.processHook(pane, e)
                    }
                }
                codexPermissionWork[pane.id]?.work.cancel()  // a newer request replaces it (cancelled items never run)
                codexPermissionWork[pane.id] = (e.agentID ?? "", work)
                DispatchQueue.main.asyncAfter(deadline: .now() + codexPermissionGrace, execute: work)
                return
            }
        }
        let directOSCTurn = pane.hudActivity.flatMap { activity -> UUID? in
            guard !sharedCodexDelivery, e.agent == .codex, !e.isSubagent,
                  e.kind == .sessionStart || e.kind == .userPromptSubmit,
                  let session = e.sessionID, !session.isEmpty, session != pane.claudeSessionID,
                  pane.claudeSessionID == nil || (e.kind == .sessionStart && e.source == "startup"),
                  pane.codexReport != nil, activity.startedAt == pane.codexTurnStartedAt else { return nil }
            let foreground = pane.foregroundPID
            let startedAt = hudEventTime(e)
            guard foreground > 0, e.claudePGID == foreground,
                  pane.hudClearedAt.map({ startedAt > $0 }) ?? true,
                  abs(startedAt.timeIntervalSince(activity.startedAt)) <= Self.codexBindWindow else { return nil }
            return activity.id
        }
        processHook(pane, e, matchedOSCTurn: matchedOSCTurn ?? directOSCTurn)
    }

    private func hudEventTime(_ event: HookEvent) -> Date {
        (event.sentAtNanos ?? event.receivedAtNanos)
            .map { Date(timeIntervalSince1970: Double($0) / 1_000_000_000) } ?? Date()
    }

    private func isInvalidatedNativeHook(_ pane: Pane, _ event: HookEvent) -> Bool {
        guard event.agent == .claude || event.agent == .agy,
              let cutoff = pane.nativeInvalidatedAtNanos,
              let stamp = event.sentAtNanos ?? event.receivedAtNanos else { return false }
        return stamp <= cutoff
    }

    private func invalidateNativeEvents(_ pane: Pane, at stamp: UInt64) {
        pane.nativeInvalidatedAtNanos = max(pane.nativeInvalidatedAtNanos ?? 0, stamp)
    }

    private func conflictsWithNativeOwner(_ pane: Pane, _ event: HookEvent) -> Bool {
        guard !event.isSubagent, let app = pane.programApp,
              Self.nativeProgramAgent(app) == event.agent,
              pane.programGroup == pane.foregroundPID else { return false }
        if let group = event.claudePGID { return group != pane.programGroup }
        guard let bound = pane.nativeHookGroup, bound != pane.programGroup else { return false }
        return event.sessionID == nil || event.sessionID == pane.claudeSessionID
    }

    private func promotesObservedNativeTurn(_ pane: Pane, _ event: HookEvent, at time: Date) -> Bool {
        let turn = pane.nativeProgramTurn
        guard !event.isSubagent, event.kind == .userPromptSubmit || (event.kind == .preInvocation && event.invocationNum == 0),
              turn.observedStart, !turn.expectsStop, turn.stop == nil,
              let start = turn.startedAt, time <= start, start.timeIntervalSince(time) <= Self.nativeStartCorrelationWindow,
              let session = event.sessionID, !session.isEmpty, session == pane.claudeSessionID,
              let group = event.claudePGID, group == pane.foregroundPID,
              pane.programGroup == 0 || group == pane.programGroup else { return false }
        return turn.previousTurnEndedAt.map { time > $0 } ?? true
    }

    private static let nativeStartCorrelationWindow: TimeInterval = 2

    // Classify before changing the session, reply or visible state.
    private enum NativeHookEffect {
        case discard, bindSession, reminder, transition
    }

    private func nativeHookEffect(_ pane: Pane, _ event: HookEvent) -> NativeHookEffect {
        guard !event.isSubagent else { return .transition }
        switch event.kind {
        case .sessionStart where event.source == "startup":
            guard let session = event.sessionID, !session.isEmpty,
                  pane.claudeSessionID == nil || pane.claudeSessionID == session,
                  pane.nativeProgramTurn.observedStart || pane.nativeProgramTurn.expectsStop,
                  pane.programGroup > 0, event.claudePGID == pane.programGroup,
                  pane.programGroup == pane.foregroundPID else { return .transition }
            return .bindSession
        case .notification where event.notificationType == "idle_prompt":
            // Compaction uses this reminder to restore the pre-compaction state.
            return pane.agent.isCompacting ? .transition : .reminder
        case .stop where event.agent == .agy:
            if let stamp = event.sentAtNanos, stamp > 0,
               let previous = pane.nativeProgramTurn.stop?.sentAtNanos, stamp < previous {
                return .discard
            }
            return .transition
        default:
            return .transition
        }
    }

    /// `handleHook` once the event is accepted (and, for a Codex permission request, still pending).
    func processHook(_ pane: Pane, _ e: HookEvent, matchedOSCTurn: UUID? = nil) {
        if isInvalidatedNativeHook(pane, e) || conflictsWithNativeOwner(pane, e) { return }
        if e.isSubagent, let sid = e.sessionID, let bound = pane.claudeSessionID, sid != bound { return }
        let eventTime = hudEventTime(e)
        let usesCodexOSC = e.agent == .codex && pane.codexReport != nil
        let usesNativeOSC = pane.programApp.flatMap(Self.nativeProgramAgent) == e.agent
        let promotesNativeTurn = (e.agent == .claude || e.agent == .agy)
            && promotesObservedNativeTurn(pane, e, at: eventTime)
        if usesNativeOSC, !e.isSubagent,
           [.userPromptSubmit, .preInvocation, .permissionRequest, .stop, .stopFailure, .postToolUse, .postToolUseFailure].contains(e.kind) {
            if let group = e.claudePGID, group != pane.programGroup { return }
            if let start = pane.nativeProgramTurn.startedAt, eventTime < start, !promotesNativeTurn { return }
        } else if !e.isSubagent, e.kind == .stop, e.agent == .claude || e.agent == .agy,
                  pane.nativeProgramTurn.expectsStop,
                  let start = pane.nativeProgramTurn.startedAt, eventTime < start {
            return
        }
        let effect = usesNativeOSC ? nativeHookEffect(pane, e) : .transition
        if effect == .discard { return }
        let bindsObservedTurn = effect == .bindSession
        let exitedNative = pane.lastWords.flatMap { Self.nativeProgramAgent($0.app) } == e.agent
        var preservesNativeResult = e.kind == .sessionEnd
            && (pane.nativeResultAgent == e.agent || usesNativeOSC || exitedNative) && pane.agent.state == .done
        let parentTranscript = pane.transcriptPath
        noteAgentActivity(pane)
        // The header's mode badge follows the main agent's `permission_mode` (every event has it).
        if !e.isSubagent, let m = e.permissionMode, Self.permissionModes.contains(m), pane.permissionMode != m {
            pane.permissionMode = m
        }
        // Remember the session for `claude --resume` / `codex resume` on restore.
        let before = pane.claudeSessionID
        var verifiedCodexStart: Date?
        if e.kind == .sessionEnd {
            pane.claudeSessionID = nil
            if e.agent == .claude || e.agent == .agy { pane.nativeHookGroup = nil }
            pane.claudePID = nil
            pane.resumeCommand = nil
            pane.resumeEnvironment = [:]
            pane.claudeEnvironment = [:]
        } else if !e.isSubagent, let sid = e.sessionID, !sid.isEmpty {
            if sid != pane.claudeSessionID {
                let bindsPermission = usesNativeOSC && before == nil && e.kind == .permissionRequest
                    && pane.programGroup > 0 && e.claudePGID == pane.programGroup && pane.programGroup == pane.foregroundPID
                let handoff = pane.hudActivity.flatMap { activity in
                    let matchedCodex = usesCodexOSC && activity.id == matchedOSCTurn
                    return bindsObservedTurn || bindsPermission || matchedCodex ? activity : nil
                }
                pane.claudePID = e.claudePID
                pane.agentKind = e.agent
                pane.claudeSessionID = sid
                if let handoff {
                    pane.hudActivity = handoff
                }
                if usesCodexOSC, let handoff {
                    verifiedCodexStart = abs(eventTime.timeIntervalSince(handoff.startedAt)) <= Self.codexBindWindow
                        ? min(handoff.startedAt, eventTime) : handoff.startedAt
                }
            }
            if let tp = e.transcriptPath, !tp.isEmpty, tp != pane.transcriptPath { pane.transcriptPath = tp }
            if pane.claudePID == nil { pane.claudePID = e.claudePID }
            if e.agent == .claude || e.agent == .agy, let group = e.claudePGID, group == pane.foregroundPID {
                pane.nativeHookGroup = group
            }
        }
        if !e.isSubagent, e.kind == .sessionStart, e.source == "clear" {
            pane.clearHUDActivity(at: eventTime)
            if e.agent == .codex {
                pane.hudCodexQuotaInvalidatedAt = max(pane.hudCodexQuotaInvalidatedAt, eventTime)
            }
        }
        let isNewAgyTurn = !e.isSubagent && e.kind == .preInvocation
            && (pane.agent.state == .idle || pane.agent.state == .done || e.invocationNum == 0)
        if promotesNativeTurn {
            pane.nativeProgramTurn.expectsStop = true
        } else if !e.isSubagent && ([.userPromptSubmit, .interrupt].contains(e.kind)
            || (e.kind == .sessionEnd && !usesNativeOSC && !exitedNative)
            || (e.kind == .sessionStart && e.source == "clear")
            || isNewAgyTurn || (e.kind != .sessionEnd && before != nil && before != pane.claudeSessionID)) {
            pane.nativeProgramTurn = NativeProgramTurn(startedAt: eventTime,
                                                       expectsStop: e.kind == .userPromptSubmit || isNewAgyTurn)
            if !preservesNativeResult { pane.nativeResultAgent = nil }
            if usesNativeOSC { pane.programReport = nil }
        }
        if usesNativeOSC, !e.isSubagent, e.kind == .interrupt {
            pane.hudInterruptedAt = max(pane.hudInterruptedAt ?? .distantPast, eventTime)
        }
        if (e.agent == .claude || e.agent == .agy), !e.isSubagent,
           e.kind == .interrupt || (e.kind == .sessionStart && e.source == "clear") {
            invalidateNativeEvents(pane, at: e.sentAtNanos ?? e.receivedAtNanos ?? clock_gettime_nsec_np(CLOCK_REALTIME))
        }
        let isNonHumanUserPrompt = !e.isSubagent && e.kind == .userPromptSubmit
            && e.prompt.map(Transcript.isNonHumanPromptText) == true
        if !promotesNativeTurn && !usesCodexOSC
            && ((!e.isSubagent && e.kind == .userPromptSubmit && (!isNonHumanUserPrompt || pane.openHUDActivityID == nil))
                || isNewAgyTurn) {
            pane.startHUDActivity(at: eventTime)
        }
        if !usesCodexOSC && !e.isSubagent && e.kind == .interrupt {
            pane.finishHUDActivity(pane.openHUDActivityID, at: eventTime)
        }
        // A new prompt or session: a pending look for an Esc interrupt is about the old turn.
        if [.userPromptSubmit, .sessionStart, .sessionEnd].contains(e.kind) || isNewAgyTurn { interruptChecks[pane.id] = nil }
        if pane.claudeSessionID != before {
            if e.kind == .sessionStart || before == nil { captureResumeCommand(pane, e) }
            scheduleSave()
        }
        if !e.isSubagent {
            updateStatusLineBinding(for: pane, previousSession: before, event: e)
        }

        let isResumed = e.source != "clear" && pane.restoredDoneSession != nil && e.sessionID == pane.restoredDoneSession
        let resetForStart = e.kind == .sessionStart && e.source != "compact" && !isResumed && !bindsObservedTurn
        let codexRebind = e.agent == .codex && pane.claudeSessionID != nil && pane.claudeSessionID != before
        if resetForStart || codexRebind {
            // A SessionStart can follow the prompt that already bound this same matched turn.
            if verifiedCodexStart == nil, let matchedOSCTurn, pane.hudActivity?.id == matchedOSCTurn,
               usesCodexOSC, let before, e.sessionID == before {
                verifiedCodexStart = pane.hudCodexQuotaSince
            }
            resetTelemetryWork(for: pane, codexQuotaSince: verifiedCodexStart ?? Date())
            model.telemetryStore?.clear(paneID: pane.id)
            pane.hookModel = nil
        }
        if codexRebind { pane.hover.loadedPath = nil }

        if !e.isSubagent, e.agent != .claude {
            clearCommandHandoffTracking(for: pane.id)
            if pane.commandHandoffs.hasAnyState {
                pane.commandHandoffs.invalidate()
            }
        } else if !e.isSubagent, e.agent == .claude, e.kind != .sessionStart, e.kind != .sessionEnd,
                  let tp = e.transcriptPath, !tp.isEmpty,
                  pane.commandHandoffs.transcriptPath != tp {
            let prevGen = pane.commandHandoffs.generation
            pane.commandHandoffs.noteTranscriptPath(tp)
            if pane.commandHandoffs.generation != prevGen {
                clearCommandHandoffTracking(for: pane.id)
            }
        }

        var shouldEvaluateResumeHandoffs = false

        // Titles, message actions, History.
        switch e.kind {
        case .sessionStart:
            titleSessionStarted(pane, e)
            if resetForStart { attended(pane) }
            pane.relaunchingSessionID = nil
            pane.rewoundFrom = nil
            if !e.isSubagent, e.agent == .claude {
                let nextSid = pane.claudeSessionID ?? e.sessionID
                let nextTP = e.transcriptPath ?? pane.transcriptPath
                let sameSession = nextSid != nil && nextSid == pane.commandHandoffs.sessionID
                let sameCompact = e.source == "compact" && sameSession
                    && (nextTP == nil || nextTP == pane.commandHandoffs.transcriptPath)
                if bindsObservedTurn && sameSession {
                    let generation = pane.commandHandoffs.generation
                    pane.commandHandoffs.noteTranscriptPath(nextTP)
                    if pane.commandHandoffs.generation != generation { clearCommandHandoffTracking(for: pane.id) }
                } else if !sameCompact {
                    let prevGen = pane.commandHandoffs.generation
                    pane.commandHandoffs.noteSessionStart(
                        sessionID: nextSid,
                        transcriptPath: nextTP,
                        source: e.source
                    )
                    if pane.commandHandoffs.generation != prevGen {
                        clearCommandHandoffTracking(for: pane.id)
                    }
                }
                if e.source == "resume" || isResumed {
                    noteCommandHandoffResumed(for: pane, sessionID: nextSid)
                    shouldEvaluateResumeHandoffs = true
                }
            }
        case .userPromptSubmit:
            if !isNonHumanUserPrompt {
                pane.promptAt = ProcessInfo.processInfo.systemUptime
                promptSubmitted(pane, prompt: e.prompt)
                attended(pane)
            }
            if !e.isSubagent, e.agent == .claude, !promotesNativeTurn {
                clearCommandHandoffTracking(for: pane.id)
                let lastTurn = pane.hover.turns.last
                pane.commandHandoffs.noteUserPromptSubmit(
                    sessionID: pane.claudeSessionID ?? e.sessionID,
                    transcriptPath: e.transcriptPath ?? pane.transcriptPath,
                    existingLastTurnUUID: lastTurn?.uuid,
                    existingLastReplyVersion: Self.commandHandoffReplyVersion(for: lastTurn)
                )
            }
        case .preInvocation:
            if isNewAgyTurn {
                pane.promptAt = ProcessInfo.processInfo.systemUptime
                attended(pane)
            }
        case .stop where !e.isSubagent:
            pane.lastReply = e.lastAssistantMessage
            pane.lastReplyAt = ProcessInfo.processInfo.systemUptime
            if e.agent == .claude || e.agent == .agy {
                pane.nativeProgramTurn.stop = e
                pane.nativeProgramTurn.stopObservedAt = eventTime
            }
            if e.agent == .claude, !usesNativeOSC {
                // A hook-only Stop can be the first turn boundary we see. Evaluate it
                // even when the preceding turn used the same pane and session.
                pane.nativeProgramTurn.handoffRegistered = false
            }
            if e.agent == .agy, let fullyIdle = e.fullyIdle {
                pane.nativeProgramTurn.antigravityBackground = !fullyIdle
            }
            scheduleTitleRefresh(pane)
            history.scheduleRefresh()
        case .sessionEnd:
            hideHoverActions(pane)
            history.scheduleRefresh()
            if usesNativeOSC {
                let reporter = pane.programApp.map { (app: $0, group: pane.programGroup) }
                let preserveTurn = !preservesNativeResult || pane.nativeProgramTurn.completionNotificationDeferred
                forgetProgramReport(pane, preservingNativeTurn: preserveTurn)
                // A foreground reporter can still clear older events after its result was published.
                if let reporter, preserveTurn || reporter.group == pane.foregroundPID {
                    retainNativeLastWords(pane, reporter)
                }
            }
            if usesNativeOSC || exitedNative { releaseExitedNativeCompletion(pane) }
            preservesNativeResult = preservesNativeResult || (pane.nativeResultAgent == e.agent && pane.agent.state == .done)
                || (pane.lastWords != nil && pane.nativeProgramTurn.pendingCompletion != nil)
            resetAfterClaude(pane, preservingNativeResult: preservesNativeResult)
        default:
            break
        }
        if !e.isSubagent, e.kind != .sessionEnd, let m = e.model, !m.isEmpty, pane.hookModel != m {
            pane.hookModel = m
        }
        if (e.kind == .stop || (Self.shouldRefreshGitAfterTool(e.toolName) && (e.kind == .postToolUse || e.kind == .postToolUseFailure))),
           pane.workspace === model.selected,
           pane === pane.workspace?.focusedPane,
           let cwd = pane.cwd {
            model.gitDiffService.refresh(
                cwd: cwd,
                debounceMs: e.kind == .stop ? 400 : 1500,
                includeHunks: false
            )
        }
        if [.sessionStart, .userPromptSubmit, .preInvocation, .postToolUse, .postToolUseFailure, .stop].contains(e.kind) {
            scheduleTelemetryRefresh(pane, delay: e.kind == .stop ? 0.05 : 0.2)
        }
        if pane.workspace === model.selected { scheduleOverlayRefresh(pane, delay: 0.25) }

        // Observed properties are set only when they change: an equal write still redraws the sidebar.
        if e.kind == .preToolUse, !e.isSubagent, let tool = e.toolName {
            let t = e.toolArgument.map { "\(tool) · \($0)" } ?? tool
            if pane.lastTool != t { pane.lastTool = t }
        }
        // 壓縮中：workspace 列第 2 行顯示 Compacting，不顯示上一個回合的工具（beat: compaction-running-state.feature）。
        // 下一個 PreToolUse 會覆蓋它，UserPromptSubmit 會清掉它。
        if e.kind == .preCompact, !e.isSubagent, pane.lastTool != "Compacting" { pane.lastTool = "Compacting" }
        // 壓縮結束（SessionStart(compact) 或 PostCompact）：回合中的自動壓縮之後 Claude 可能還沒呼叫工具，別讓它一直顯示 Compacting。
        if e.kind == .postCompact || (e.kind == .sessionStart && e.source == "compact"), !e.isSubagent,
           pane.lastTool == "Compacting" { pane.lastTool = nil }
        if e.kind == .userPromptSubmit || isNewAgyTurn {
            if pane.failed { pane.failed = false }
            if pane.lastTool != nil { pane.lastTool = nil }
            if pane.alertDetail != nil { pane.alertDetail = nil }
        }

        // A codex that reports its own state (OSC 7501) has it from there: hooks only bring the
        // text of its alerts (and a late one fills in the row's detail, without a second alert).
        if e.agent == .codex, pane.codexReport != nil {
            let isResumedCodex = e.kind == .sessionStart && e.source != "clear" && pane.restoredDoneSession != nil && e.sessionID == pane.restoredDoneSession
            if e.kind == .sessionStart {
                if e.source != "compact" && !isResumedCodex { pane.agent.resetToolStream() }
                pane.restoredDoneSession = nil
            }
            pane.agent.recordToolEvent(e)
            switch e.kind {
            case .stop where !e.isSubagent:
                pane.codexTurnReply = e.lastAssistantMessage
                if pane.agent.state == .done, !pane.failed, pane.alertDetail == nil {
                    pane.alertDetail = e.lastAssistantMessage.flatMap(Self.firstLine)
                }
            case .permissionRequest:
                pane.codexAsk = e.toolName.map { "Permission: \($0)" }
                if pane.needsInput, pane.alertDetail == Self.describe(.permission, agent: pane.agentKind) { pane.alertDetail = pane.codexAsk }
            case .subagentStart, .subagentStop:
                // The count only (subagent events never change the state).
                var agent = pane.agent
                agent.handle(e, focused: false)
                if agent != pane.agent { pane.agent = agent }
            default:
                break
            }
            schedulePaneChrome(pane)
            return
        }

        let focused = isPaneFocused(pane)
        if e.agent == .claude, !e.isSubagent,
           [.userPromptSubmit, .preToolUse, .postToolUse, .postToolUseFailure, .permissionRequest,
            .stop, .stopFailure, .sessionStart, .sessionEnd, .interrupt].contains(e.kind) {
            clearClaudeShellWatch(pane)
        }
        var agent = pane.agent
        let wasWaitingForUsageLimit = agent.usageLimitResets != nil
        // The restored agent resuming its own session: it still sits on the done turn it ended on.
        let resumed = e.kind == .sessionStart && e.source != "clear" && pane.restoredDoneSession != nil && e.sessionID == pane.restoredDoneSession
        if e.kind == .sessionStart { pane.restoredDoneSession = nil }
        let t: AgentTransition?
        if promotesNativeTurn {
            agent.recordToolEvent(e)
            t = takeDeferredCompletionNotice(pane, reply: nil, agent: &agent, focused: focused)
        } else if resumed || preservesNativeResult || bindsObservedTurn || effect == .reminder {
            t = nil
        } else if usesNativeOSC {
            t = nativeHookTransition(pane, e, agent: &agent, focused: focused, at: eventTime)
        } else {
            t = agent.handle(e, focused: focused)
            // The first tool or approval can start a turn before OSC binds.
            // Rotate only on entry, never on subsequent tools or child events.
            if e.agent == .claude, !e.isSubagent,
               pane.agent.state == .done || pane.agent.state == .idle,
               agent.state != .done, agent.state != .idle,
               [.preToolUse, .postToolUse, .postToolUseFailure, .permissionRequest, .elicitation, .notification].contains(e.kind) {
                beginObservedNativeTurn(pane, at: eventTime)
            }
        }
        if let t, t.from != .done, t.to == .done, let activity = pane.hudActivity, activity.endedAt == nil {
            guard eventTime >= activity.startedAt else { return }
            pane.finishHUDActivity(activity.id, at: eventTime)
        }
        if agent != pane.agent {
            if (agent.state == .done) != (pane.agent.state == .done) { scheduleSave() }  // (a relaunch shows ✓ again)
            // A wait that ended or began: its deadline is computed afresh (even within one burst of events).
            if agent.usageLimitResets != pane.agent.usageLimitResets { pane.usageLimitDeadline = nil }
            pane.agent = agent
        }
        if shouldEvaluateResumeHandoffs {
            evaluateCommandHandoffsAfterHook(pane)
        }
        if usesNativeOSC || e.kind == .stop || e.kind == .subagentStop { registerNativeCommandHandoff(pane) }
        if e.kind == .subagentStop || (e.kind == .stop && !e.isSubagent)
            || (e.isSubagent && [.preToolUse, .postToolUse, .postToolUseFailure, .permissionRequest].contains(e.kind)) {
            loadHUDChildUsage(pane, event: e, parentPath: parentTranscript)
        }
        // Background tool activity updates the sidebar through observed fields. The existing
        // attention timer can recalculate the later quiet deadline when it next fires.
        if pane.workspace !== model.selected, attentionWork != nil,
           !wasWaitingForUsageLimit, agent.usageLimitResets == nil,
           pane.nativeProgramTurn.pendingCompletion == nil,
           let t, t.from == .running, t.to == .running, t.alert == nil, t.notify == nil,
           e.kind == .preToolUse || e.kind == .postToolUse || e.kind == .postToolUseFailure {
            return
        }
        let notification = apply(t, to: pane, focused: focused)
        if !e.isSubagent, e.agent != .codex, e.kind == .permissionRequest, let notification {
            pane.nativeProgramTurn.permissionID = e.toolUseID
            pane.nativeProgramTurn.permissionNotification = notification
        }
        if !e.isSubagent, e.agent == .claude || e.agent == .agy, e.kind == .stopFailure,
           case .failed = t?.alert, let notification {
            pane.nativeProgramTurn.failureNotification = notification
        }
        if let notification, promotesNativeTurn
            || (!e.isSubagent && [.claude, .agy].contains(e.agent) && e.kind == .stop)
            || (e.agent == .claude && e.kind == .subagentStop && agent.state == .done) {
            pane.nativeProgramTurn.completionNotification = notification
        }
        if usesNativeOSC { releaseNativeCompletion(pane) }
    }

    private static let readOnlyTools: Set<String> = [
        "Read", "Grep", "Glob", "LS", "WebFetch", "WebSearch",
        "TodoRead", "TodoWrite", "TaskOutput", "TaskList", "TaskGet",
        "AskUserQuestion", "NotebookRead",
        "read_file", "view_file", "list_dir", "find_by_name",
        "grep_search", "search_web", "read_url_content", "list_permissions",
        "ask_question", "ask_permission",
    ]

    static func shouldRefreshGitAfterTool(_ toolName: String?) -> Bool {
        guard let name = toolName, !name.isEmpty else { return false }
        return !readOnlyTools.contains(name)
    }

    /// Badge, row detail, bell list and the one notification for a state transition.
    @discardableResult
    func apply(_ t: AgentTransition?, to pane: Pane, focused: Bool) -> UUID? {
        var notificationID: UUID?
        if let alert = t?.alert {
            switch alert {
            case .needsInput(let reason, let message):
                pane.failed = false
                pane.alertDetail = message ?? Self.describe(reason, agent: pane.agentKind)
            case .done(let last):
                pane.failed = false
                pane.alertDetail = last.flatMap(Self.firstLine)
            case .failed(let type):
                pane.failed = true
                pane.alertDetail = type
            }
            pane.lastAlertAt = Date()
            if !focused { pane.unread += 1 }
            let kind: String
            switch alert {
            case .needsInput: kind = "needsInput"
            case .done: kind = "done"
            case .failed: kind = "failed"
            }
            if kind != "failed" { noteAttentionNeeded(pane) }
            let entry = NotificationEntry(
                paneID: pane.id, workspaceID: pane.workspace?.id, title: pane.workspace?.title ?? "lmux",
                message: pane.alertDetail ?? pane.display.label, kind: kind, read: focused)
            model.recordNotification(entry)
            notificationID = entry.id
        }
        if let n = t?.notify {
            notifier.post(title: pane.workspace?.title ?? "lmux", body: Self.body(n, agent: pane.agentKind), paneID: pane.id,
                          kind: Self.kind(n))
        }
        schedulePaneChrome(pane)
        return notificationID
    }

    /// The chrome a hook event can change (the pane's ring and header, the content header, the
    /// Dock badge, reminders), once per runloop turn for every event that came in: busy agents
    /// send a burst of events, and only the panes they name are looked at.
    func schedulePaneChrome(_ pane: Pane) {
        chromePending.insert(pane.id)
        guard !chromeScheduled else { return }
        chromeScheduled = true
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.flushPaneChrome() } }
    }

    func flushPaneChrome() {
        guard chromeScheduled else { return }
        chromeScheduled = false
        let ids = chromePending
        chromePending = []
        let inspectorFocused = inspectorTerminalHasFocus
        let active = isAppActive
        let sel = model.selected
        var shown = false
        for id in ids {
            guard let p = pane(id: id), let ws = p.workspace else { continue }
            let focused = !inspectorFocused && ws === sel && ws.focusedPane === p
            if p.isFocused != focused { p.isFocused = focused }
            if focused && active && p.unread > 0 { p.unread = 0 }
            if ws === sel {
                shown = true
                if let view = p.existingView {
                    view.ring.setShown(p.showsRing && settings.unreadRing, animated: !model.reduceMotion)
                    view.header.focused = focused
                    view.header.needsInput = p.needsInput
                    view.header.modeBadge = p.modeBadge
                }
            }
        }
        if shown, let sel {
            refreshHeaders(sel)
            root.updateHeader()
        }
        updateAgeTick()
        updateDockBadge()
        updatePulseMotion()
        updateAttention()
    }

    /// Claude left the pane (SessionEnd, or it's gone without one: killed, Ctrl-C twice). The pane
    /// is a shell again: no agent state, no input label, and its title goes back to the shell's
    /// (the session's auto title lives on in History). A title the user set stays.
    func resetAfterClaude(_ pane: Pane, preservingNativeResult: Bool = false) {
        resetTelemetryWork(for: pane)
        model.telemetryStore?.clear(paneID: pane.id)
        forgetCodexReport(pane)
        clearClaudeShellWatch(pane)
        pane.claudeSessionID = nil
        pane.hookModel = nil
        if !preservingNativeResult { pane.lastReply = nil }
        pane.claudePID = nil
        pane.resumeCommand = nil
        pane.resumeEnvironment = [:]
        pane.claudeEnvironment = [:]
        if !preservingNativeResult {
            pane.nativeResultAgent = nil
            pane.agent = PaneAgent()
            pane.failed = false
            pane.alertDetail = nil
        }
        pane.hudActivity = nil
        pane.lastTool = nil
        pane.permissionMode = nil
        if !pane.titleState.isManual { pane.titleState = TitleState() }
        pane.titleSession = nil
        pane.transcriptPath = nil
        clearCommandHandoffTracking(for: pane.id)
        pane.commandHandoffs.invalidate()
        hideHoverActions(pane)
        refreshInputLabel(pane)
        if let ws = pane.workspace { refreshHeaders(ws) }
        refreshPaneChrome()
        scheduleSave()
    }

    private func hasNativeWait(_ pane: Pane) -> Bool {
        pane.programReport == .blocked && pane.programApp.flatMap(Self.nativeProgramAgent) != nil
            && pane.programGroup == pane.foregroundPID
    }

    /// Look briefly after input for work that did not send a start hook. Reads the active
    /// screen so it still works with Claude's terminal title disabled.
    func checkClaudeWorkingAfterInput(_ pane: Pane, detectLocalShell: Bool = true) {
        guard let session = pane.claudeSessionID, !pane.runsCodex, let pid = pane.claudePID,
              !hasNativeWait(pane) else { return }
        let allowLocalShell: Bool
        switch pane.agent.state {
        case .idle, .done:
            allowLocalShell = detectLocalShell && pane.agentKind == .claude
        case .needsInput(.permission):
            allowLocalShell = false
        default: return
        }
        let existingShells = allowLocalShell ? ClaudeProcess.detachedShellChildren(of: pid) : []
        let check = UUID()
        let stateChanged = pane.stateChangedAt
        pane.claudeWorkCheck = check
        Task { [weak self, weak pane] in
            for delay in [100, 200, 400] {
                await sleepMs(delay)
                guard let self, let pane, pane.claudeWorkCheck == check,
                      self.pane(id: pane.id) === pane, pane.claudeSessionID == session,
                      pane.stateChangedAt == stateChanged, !self.hasNativeWait(pane) else { return }
                let foreground = pane.foregroundPID
                guard foreground > 0, getpgid(pid) == foreground else { return }
                if let screen = pane.surface?.activeText(),
                   Self.screenWorking(screen.components(separatedBy: "\n")) {
                    self.claudeStartedWorking(pane)
                    return
                }
                if allowLocalShell,
                   let shellPID = ClaudeProcess.detachedShellChild(of: pid, excluding: existingShells) {
                    self.claudeStartedShellCommand(pane, childPID: shellPID)
                    return
                }
            }
        }
    }

    private func claudeStartedShellCommand(_ pane: Pane, childPID: pid_t) {
        claudeStartedWorking(pane)
        guard pane.agent.state == .running else { return }
        watchClaudeShellChild(pane, pid: childPID)
    }

    private func watchClaudeShellChild(_ pane: Pane, pid: pid_t) {
        clearClaudeShellWatch(pane)
        pane.claudeShellPID = pid
        let src = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        let exited: () -> Void = { [weak self, weak pane, weak src] in
            guard let src, !src.isCancelled else { return }
            src.cancel()
            guard let self, let pane else { return }
            MainActor.assumeIsolated { self.claudeShellChildExited(pane, pid: pid) }
        }
        src.setEventHandler(handler: exited)
        // Registration is asynchronous: if the child exited before the kernel watch installed, finish now.
        src.setRegistrationHandler {
            if !ClaudeProcess.isLive(pid) { exited() }
        }
        pane.claudeShellWatch = src
        src.resume()
    }

    private func claudeShellChildExited(_ pane: Pane?, pid: pid_t) {
        guard let pane, self.pane(id: pane.id) === pane, pane.claudeShellPID == pid else { return }
        clearClaudeShellWatch(pane)
        guard pane.agentKind == .claude, pane.runsClaude, pane.agent.state == .running else { return }
        pane.nativeProgramTurn = NativeProgramTurn()
        let focused = isPaneFocused(pane)
        var agent = pane.agent
        guard let transition = agent.claudeShellCommandFinished(focused: focused) else { return }
        pane.agent = agent
        noteAgentActivity(pane)
        apply(transition, to: pane, focused: focused)
        scheduleSave()
    }

    func clearClaudeShellWatch(_ pane: Pane) {
        pane.claudeShellWatch?.cancel()
        pane.claudeShellWatch = nil
        pane.claudeShellPID = nil
    }

    private func claudeStartedWorking(_ pane: Pane) {
        var agent = pane.agent
        guard agent.claudeStartedWorking() else { return }

        if pane.agentKind == .claude, pane.agent.state == .idle || pane.agent.state == .done {
            beginObservedNativeTurn(pane, at: Date())
            pane.programReport = nil
        }
        if pane.agent.state == .done {
            pane.promptAt = ProcessInfo.processInfo.systemUptime
            if pane.lastTool != nil { pane.lastTool = nil }
            if pane.failed { pane.failed = false }
            scheduleSave()
        }
        if pane.alertDetail != nil { pane.alertDetail = nil }
        noteAgentActivity(pane)
        pane.agent = agent
        schedulePaneChrome(pane)
    }

    /// Esc / Ctrl+C in a pane where Claude Code is working. Claude sends no hook when the turn
    /// stops that way; it ends the turn in the transcript with `[Request interrupted by user…]`.
    /// So look there once shortly after the key (and once more if it isn't written yet), reading
    /// only what Claude appended, and move the pane to idle if the turn ended: no alert, no
    /// notification. Esc before any reply text writes no marker (Claude puts the prompt back in
    /// its input box); then Claude's own terminal title, back to `✳` from its working spinner, is
    /// the sign at the last look. Esc that stopped nothing (closed a menu) leaves the pane
    /// running. Nothing runs without the key. Codex sends its own Interrupt hook. Not while the turn
    /// waits for a usage limit: Claude sits at its prompt then (`✳`), and the wait isn't stopped by a key.
    func interruptKeyPressed(_ pane: Pane, esc: Bool = true) {
        if esc { pane.lastEscKey = Date() }
        let activity = pane.openHUDActivityID
        guard pane.agentKind == .claude, pane.runsClaude,
              activity != nil || pane.agent.state == .running || pane.needsInput,
              pane.agent.usageLimitResets == nil, !pane.agent.awaitingBackgroundSubagents,
              let path = pane.transcriptPath, TranscriptPath.isClaudeTranscript(path) else { return }
        guard interruptChecks[pane.id] == nil else { return }
        let offset = FileStamp.of(path)?.size
        let session = pane.claudeSessionID
        let wasAtPrompt = pane.surface?.title.hasPrefix("✳") == true
        let generation = telemetryGeneration[pane.id, default: 0]
        let token = UUID()
        interruptChecks[pane.id] = token
        Task { [weak self, weak pane] in
            guard let self, let pane else { return }
            defer {
                if self.interruptChecks[pane.id] == token { self.interruptChecks[pane.id] = nil }
            }
            @MainActor func stillChecking() -> Bool {
                self.interruptChecks[pane.id] == token && pane.transcriptPath == path
                    && pane.claudeSessionID == session && pane.openHUDActivityID == activity
                    && self.telemetryGeneration[pane.id, default: 0] == generation
                    && pane.agent.usageLimitResets == nil && !pane.agent.awaitingBackgroundSubagents
            }
            for (n, delay) in [300, 900].enumerated() {
                await sleepMs(delay)
                guard stillChecking() else { return }
                let snapshot = await self.transcripts.snapshot(pane: pane.id, path: path)
                guard stillChecking() else { return }
                if let snapshot { self.apply(snapshot, path: path, to: pane, telemetryGen: generation) }
                let newMarker = offset.map { boundary in
                    snapshot?.turns.last?.interruptOffset.map { $0 >= boundary } ?? false
                } ?? false
                // 壓縮中按 Esc：Claude 取消壓縮，不會寫中斷標記，標題也不一定變回 ✳（beat: compaction-running-state.feature）。
                // 看狀態機的旗標，不看第 2 行的文字：回合中的自動壓縮結束後，旗標是 false。
                let returnedToPrompt = !wasAtPrompt && pane.surface?.title.hasPrefix("✳") == true
                if newMarker || (n == 1 && (pane.agent.isCompacting || returnedToPrompt)) {
                    self.confirmClaudeInterruption(pane, activity: activity)
                    self.log("interrupted with no hook: pane=\(pane.id) idle")
                    return
                }
            }
        }
    }

    func confirmClaudeInterruption(_ pane: Pane, activity: UUID?) {
        guard pane.runsClaude, pane.openHUDActivityID == activity,
              pane.agent.usageLimitResets == nil, !pane.agent.awaitingBackgroundSubagents,
              activity != nil || pane.agent.state == .running || pane.needsInput else { return }
        let interruptedAt = Date()
        clearClaudeShellWatch(pane)
        invalidateNativeEvents(pane, at: clock_gettime_nsec_np(CLOCK_REALTIME))
        pane.hudInterruptedAt = max(pane.hudInterruptedAt ?? .distantPast, interruptedAt)
        if pane.programApp.flatMap(Self.nativeProgramAgent) != nil {
            pane.nativeProgramTurn = NativeProgramTurn(startedAt: interruptedAt)
            pane.programReport = nil
        }
        pane.agent.userInterrupted(confirmedActiveTurn: activity != nil)
        pane.finishHUDActivity(activity, at: interruptedAt)
        interruptChecks[pane.id] = nil
        schedulePaneChrome(pane)
    }

    /// The pane's title changed (a shell prints its prompt after every command): if lmux still
    /// thinks Claude runs here but its process is gone, Claude ended without a SessionEnd.
    func checkClaudeStillRunning(_ pane: Pane) {
        // A codex that reported its state but no session (no hook reached lmux), gone with no `clear`.
        if pane.codexReport != nil, !pane.runsClaude, runningProcess(pane) == nil {
            log("codex gone without a clear: pane=\(pane.id.prefix(8))")
            forgetCodexReport(pane)
            pane.agent = PaneAgent()
            schedulePaneChrome(pane)
        }
        let hadNativeReporter = pane.programApp.flatMap(Self.nativeProgramAgent) != nil
            || pane.lastWords.flatMap { Self.nativeProgramAgent($0.app) } != nil
        programMayBeGone(pane)
        if !hadNativeReporter { pane.lastWords = nil }
        guard pane.runsClaude, !pane.busy, pane.relaunchingSessionID == nil else { return }
        let gone = pane.claudePID.map { kill($0, 0) != 0 } ?? false
        if gone || (pane.claudePID == nil && runningProcess(pane) == nil) {
            resetAfterClaude(pane, preservingNativeResult: (hadNativeReporter || pane.nativeResultAgent == pane.agentKind)
                             && pane.agent.state == .done)
        }
    }

    /// Manually clears a pane's agent status (ring, badge, state glyph) for when a hook was
    /// missed (cmux #1027/#2576): the agent process is untouched, and the next hook event updates
    /// the pane normally again.
    public func clearStatus(_ pane: Pane) {
        clearClaudeShellWatch(pane)
        invalidateNativeEvents(pane, at: clock_gettime_nsec_np(CLOCK_REALTIME))
        let clearedAt = Date()
        pane.hudCodexQuotaInvalidatedAt = max(pane.hudCodexQuotaInvalidatedAt, clearedAt)
        resetTelemetryWork(for: pane, codexQuotaSince: clearedAt)
        model.telemetryStore?.clear(paneID: pane.id)
        if let previousBoundary = pane.statusLineBoundAtNanos {
            pane.statusLineBoundAtNanos = max(previousBoundary, clock_gettime_nsec_np(CLOCK_REALTIME))
        }
        if pane.programApp.flatMap(Self.nativeProgramAgent) != nil || pane.lastWords.flatMap({ Self.nativeProgramAgent($0.app) }) != nil {
            forgetProgramReport(pane)
        } else {
            pane.nativeProgramTurn = NativeProgramTurn()
        }
        pane.lastWords = nil
        pane.nativeResultAgent = nil
        pane.agent = PaneAgent()
        pane.clearHUDActivity(at: clearedAt)
        interruptChecks[pane.id] = nil
        pane.codexTurnStartedAt = nil
        pane.codexTurnClaimed = nil
        pane.codexHeld.removeAll()
        pane.failed = false
        pane.alertDetail = nil
        pane.lastTool = nil
        pane.unread = 0
        pane.attentionSince = nil
        // What was already on its way for it is cleared too: Codex's pending "needs input" and a
        // coalesced `lmux notify` would otherwise bring the ring / badge back a moment later.
        codexPermissionWork.removeValue(forKey: pane.id)?.work.cancel()
        notifyGate[pane.id]?.work?.cancel()
        notifyGate[pane.id]?.work = nil
        notifyGate[pane.id]?.pending = nil
    }

    /// The row's "Clear Status": every pane of the workspace (or the selection it's part of, via
    /// `closeTargets`), plus the row's own latest `lmux notify` text.
    public func clearStatus(for ws: Workspace) {
        for w in closeTargets(for: ws) {
            for p in w.panes { clearStatus(p) }
            w.notification = nil
        }
        refreshPaneChrome()
        updateAttention()
        scheduleSave()
    }

    /// Capture how the pane's claude was started, so restore resumes it the same way (R11).
    func captureResumeCommand(_ pane: Pane, _ e: HookEvent) {
        guard let sid = pane.claudeSessionID, ClaudeCommand.isSessionID(sid) else { pane.resumeCommand = nil; return }
        // Allowlisted names only (lmux-hook filters too; never trust the wire for this).
        if e.claudePID != nil { pane.claudeEnvironment = e.claudeEnvironment.filter { HookClient.replayable($0.key) } }
        pane.resumeEnvironment = pane.claudeEnvironment
        switch pane.agentKind {
        case .codex: return captureCodexResumeCommand(pane, e, sessionID: sid)
        case .agy: return captureAgyResumeCommand(pane, e, sessionID: sid)
        case .claude: break
        }
        let p = e.claudePID ?? ClaudeProcess.representative(ofGroup: pane.foregroundPID)
        guard let cl = p.flatMap(ClaudeProcess.commandLine), let executable = cl.argv.firstIndex(where: {
            ($0 as NSString).lastPathComponent == "claude" || $0.hasSuffix("/cli.js") || $0.hasSuffix("/cli.mjs")
        }) else {
            // Not readable (or not claude): keep what we had for this session, else plain resume,
            // but only for a claude seen starting (SessionStart). Bound by some other event from a
            // process lmux can't read, the pane may hold anything: restore then starts a plain shell.
            guard e.kind == .sessionStart else {
                if !(pane.resumeCommand?.hasSuffix(" --resume " + ClaudeCommand.shellQuote(sid)) ?? false) { pane.resumeCommand = nil }
                return
            }
            if !(pane.resumeCommand?.hasSuffix(" --resume " + ClaudeCommand.shellQuote(sid)) ?? false) {
                pane.resumeCommand = ClaudeCommand.resume(argv: nil, sessionID: sid)
            }
            return
        }
        var argv = cl.argv
        let scopedPaths = [paths.claudeHooksSettings.path, paths.claudeVerificationSettings.path]
        if scopedPaths.contains(where: { argv.dropFirst(executable + 1).starts(with: ["--settings", $0]) }) {
            // The shell inserted these two arguments. Re-enter through the shell so a restored
            // or forked pane uses its own settings path, while preserving any following user flags.
            argv.replaceSubrange(executable...executable + 2, with: ["claude"])
        }
        // The command only; its env is kept apart and handed to a restored shell, never typed.
        pane.resumeCommand = ClaudeCommand.resume(argv: argv, sessionID: sid)
    }

    /// Whether `e` belongs to the Claude session the pane shows. The pane is bound to the
    /// first live top-level session (the pty's foreground claude); a `claude -p` started
    /// inside it (Claude's Bash tool, a script) inherits LMUX_PANE_ID but runs in another
    /// process group, and its events never change the pane's session, state or title.
    /// A real switch (quit + new claude, `/clear`, `/resume`) arrives as a SessionStart
    /// from the foreground claude and rebinds the pane.
    func acceptHook(_ pane: Pane, _ e: HookEvent) -> Bool {
        let sid = e.sessionID ?? ""
        let bound = pane.claudeSessionID
        // Only the pane's foreground claude may bind or switch it. A claude outside that group
        // (nohup / double fork from Claude's Bash tool reparents to launchd, so no ancestor
        // shows it) only ever reaches the session the pane already shows.
        if let pgid = e.claudePGID {
            let fg = pane.foregroundPID
            if fg > 0, pgid != fg, e.claudeAncestorGroups.contains(fg) || sid != bound || sid.isEmpty {
                return false
            }
        }
        guard let bound else { return e.kind != .sessionEnd || sid.isEmpty }
        if sid.isEmpty || sid == bound { return true }
        // A successor can send its prompt before SessionStart reaches the socket.
        if e.kind == .sessionStart { return true }
        if e.agent == .claude || e.agent == .agy, !e.isSubagent,
           e.kind == .userPromptSubmit || e.kind == .preInvocation,
           let group = e.claudePGID, let previous = pane.nativeHookGroup, previous != group,
           pane.programGroup == group, pane.foregroundPID == group,
           pane.programApp.flatMap(Self.nativeProgramAgent) == e.agent { return true }
        return false
    }

    // MARK: Codex's own status (OSC 7501)

    /// What the codex in this pane says it is doing, in its own terminal (OSC 7501). From its
    /// first report on, this is the pane's state and the source of its alerts (one notification
    /// per event); hooks still bring the session (resume, History, titles) and the alerts' text.
    func programStatus(_ pane: Pane, _ s: SurfaceView.ProgramStatus) {
        if s.app.isEmpty, s.state == .clear, detachedNativeClearReporter(pane, s) != nil {
            return otherProgramStatus(pane, s)
        }
        // Codex says `clear` (it quits) without its name. After its SessionEnd it has nothing left to clear.
        guard s.app == "codex" || (s.app.isEmpty && s.state == .clear && pane.programApp == nil
                                   && (pane.codexReport != nil || pane.ranCodex)) else { return otherProgramStatus(pane, s) }
        if let clearedAt = pane.hudClearedAt, s.at <= clearedAt { return }
        if s.state == .clear, pane.codexReport == nil, pane.codexHeld.isEmpty {
            log("codex report: pane=\(pane.id.prefix(8)) clear (already a shell)")
            return
        }
        // A new state only from a codex in the foreground (any program can print the escape).
        if s.state != .clear, s.state != pane.codexReport, !foregroundIsCodex(pane) {
            log("codex report ignored: pane=\(pane.id.prefix(8)) \(s.state): codex isn't its foreground program")
            return
        }
        log("codex report: pane=\(pane.id.prefix(8)) \(s.state)\(s.kind.map { ":" + $0 } ?? "")")
        noteAgentActivity(pane)
        if s.state != .clear { pane.ranCodex = true }
        if pane.programApp != nil { forgetProgramReport(pane) }  // (codex took the pane over)
        // While a session from Codex's shared server may still turn out to be this pane's, its
        // alert waits for it (its text, the tool asked for or the reply, comes with that
        // session's hooks), in order, each report no longer than the window after it came.
        if !pane.codexHeld.isEmpty || ([.blocked, .done].contains(s.state) && waitsForCodexSession(pane)) {
            pane.codexHeld.append(s)
            let wait = max(0, s.at.addingTimeInterval(Self.codexBindWindow).timeIntervalSinceNow)
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self, weak pane] in
                MainActor.assumeIsolated { if let self, let pane { self.releaseHeldCodexReports(pane, through: s.at) } }
            }
            return
        }
        applyProgramStatus(pane, s)
    }

    private func applyProgramStatus(_ pane: Pane, _ s: SurfaceView.ProgramStatus) {
        let was = pane.codexReport
        pane.codexReport = s.state == .clear ? nil : s.state
        let state: PaneAgent.ProgramState
        var message: String?
        switch s.state {
        case .idle:
            state = .idle
            pane.finishHUDActivity(pane.openHUDActivityID, at: s.at)
        case .working:
            state = .working
            if pane.codexTurnStartedAt == nil || (was != .working && was != .blocked) {
                // A new turn: the previous one's reply and request are no longer this turn's.
                pane.codexTurnStartedAt = s.at
                pane.startHUDActivity(at: s.at)
                pane.codexTurnReply = nil
                pane.codexAsk = nil
                if pane.failed { pane.failed = false }
                if pane.alertDetail != nil { pane.alertDetail = nil }
                DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.bindPendingCodexSessions() } }
            }
        case .blocked:
            switch s.kind {
            case "question": state = .blocked(.question); message = "Codex has a question"
            case "auth":
                state = .blocked(.permission)
                message = "Codex needs you to sign in"
                let invalidatedAt = max(pane.hudCodexQuotaInvalidatedAt, Date())
                pane.hudCodexQuotaInvalidatedAt = invalidatedAt
                pane.hudCodexQuotaSince = invalidatedAt
                telemetryGeneration[pane.id, default: 0] &+= 1
                model.telemetryStore?.quotaStore.remove(paneID: pane.id, provider: .codex)
            default: state = .blocked(.permission); message = pane.codexAsk
            }
        case .done:
            state = .done
            pane.finishHUDActivity(pane.openHUDActivityID, at: s.at)
        case .error:
            state = .error
            pane.finishHUDActivity(pane.openHUDActivityID, at: s.at)
        case .clear:
            state = .clear
            pane.codexTurnStartedAt = nil
        }
        let focused = isPaneFocused(pane)
        var agent = pane.agent
        let t = agent.report(state, message: message, lastMessage: pane.codexTurnReply, focused: focused)
        if agent != pane.agent {
            if (agent.state == .done) != (pane.agent.state == .done) { scheduleSave() }  // (a relaunch shows ✓ again)
            pane.agent = agent
        }
        apply(t, to: pane, focused: focused)
        if s.state == .clear {
            if pane.runsCodex { resetAfterClaude(pane) } else { forgetCodexReport(pane) }
        }
    }

    // MARK: Any other program's own status (OSC 7501)

    private static func nativeProgramAgent(_ app: String) -> AgentKind? {
        switch app {
        case "claude-code": .claude
        case "antigravity": .agy
        default: nil
        }
    }

    private func nativeHookTransition(_ pane: Pane, _ event: HookEvent, agent: inout PaneAgent,
                                      focused: Bool, at time: Date) -> AgentTransition? {
        guard !event.isSubagent else { return agent.handle(event, focused: focused) }
        agent.resumeFromUsageLimit(on: event)
        switch event.kind {
        case .permissionRequest:
            let turn = pane.nativeProgramTurn
            let id = event.toolUseID
            let detail = event.toolName.map { "Permission: \($0)" }
            if let id, turn.previousPermissionIDs.contains(id) { return nil }
            if let boundary = turn.lastWaitEndedAt, time < boundary { return nil }
            agent.recordToolEvent(event)
            guard case .needsInput(.permission) = agent.state else {
                pane.nativeProgramTurn.permissionID = id
                pane.nativeProgramTurn.permissionMessage = detail
                return nil
            }
            if let current = turn.permissionID, let id, current != id {
                pane.nativeProgramTurn.endWait(at: time)
                pane.nativeProgramTurn.permissionID = id
                pane.nativeProgramTurn.permissionMessage = detail
                agent.report(.working, focused: focused)
                // A distinct request ends the old wait, even if the pane blocks again immediately.
                pane.agent = agent
                return agent.report(.blocked(.permission), message: detail, focused: focused)
            }
            if let id { pane.nativeProgramTurn.permissionID = id }
            if let detail, id != nil || turn.lastWaitEndedAt == nil {
                if model.updateNotification(turn.permissionNotification, message: detail) { pane.alertDetail = detail }
            }
            return nil
        case .stop:
            if event.backgroundSubagentIDs?.isEmpty == false || event.fullyIdle == false {
                if let completion = pane.nativeProgramTurn.reportedCompletion {
                    // A Stop can declare background work after the recovery deadline. Keep
                    // the completion for the last child and preserve any existing notice.
                    pane.nativeProgramTurn.pendingCompletion = completion
                    pane.programReport = nil
                }
                return agent.handle(event, focused: focused)
            }
            agent.recordToolEvent(event)
            if let notice = takeDeferredCompletionNotice(pane, reply: event.lastAssistantMessage, agent: &agent, focused: focused) { return notice }
            if agent.state == .done, !pane.failed, let line = event.lastAssistantMessage.flatMap(Self.firstLine),
               model.updateNotification(pane.nativeProgramTurn.completionNotification, message: line) {
                pane.alertDetail = line
            }
            return nil
        case .stopFailure:
            let transition = agent.handle(event, focused: focused,
                                          preserveBackgroundOnRateLimit: pane.nativeProgramTurn.pendingCompletion != nil)
            if agent.usageLimitResets == nil { pane.nativeProgramTurn.pendingCompletion = nil }
            if case .failed(let type) = transition.alert, let id = pane.nativeProgramTurn.failureNotification {
                if let type, model.updateNotification(id, message: type) { pane.alertDetail = type }
                return nil
            }
            return transition
        case .notification where pane.nativeProgramTurn.pendingCompletion != nil && agent.usageLimitResets != nil
            && ["quota_auto_resume_stale", "quota_auto_resume_disabled"].contains(event.notificationType ?? ""):
            agent.recordToolEvent(event)
            return agent.usageLimitPassed(focused: focused, reportCompletion: false)
        case .postToolUse, .postToolUseFailure:
            if let id = event.toolUseID, id == pane.nativeProgramTurn.permissionID, agent.state == .needsInput(.permission) {
                pane.nativeProgramTurn.endWait(at: time)
                pane.programReport = .working
                return agent.handle(event, focused: focused)
            }
            fallthrough
        case .preToolUse:
            agent.recordToolEvent(event)
            return nil
        default:
            return agent.handle(event, focused: focused)
        }
    }

    private func takeDeferredCompletionNotice(_ pane: Pane, reply: String?, agent: inout PaneAgent,
                                              focused: Bool) -> AgentTransition? {
        guard agent.state == .done, !pane.failed, pane.nativeProgramTurn.completionNotificationDeferred else { return nil }
        pane.nativeProgramTurn.completionNotificationDeferred = false
        let alert = AgentAlert.done(lastMessage: reply)
        var transition = agent.report(.done, focused: focused)
        transition.alert = alert
        transition.notify = focused ? nil : alert
        return transition
    }

    private func beginObservedNativeTurn(_ pane: Pane, at time: Date) {
        let previous = pane.nativeProgramTurn
        let endedAt = [previous.previousTurnEndedAt, previous.reportedCompletion?.at, previous.pendingCompletion?.at,
                       previous.stopObservedAt, pane.hudActivityEndedAt].compactMap { $0 }.max()
        pane.nativeProgramTurn = NativeProgramTurn(startedAt: time, previousTurnEndedAt: endedAt, observedStart: true)
        pane.nativeResultAgent = nil
        // A screen poll can run after a hook-only Stop was sent. Its observation
        // time must not become a HUD cutoff for that Stop.
        if pane.programApp.flatMap(Self.nativeProgramAgent) != nil {
            pane.startHUDActivity(at: time)
        }
        if pane.agentKind == .claude, pane.claudeSessionID != nil {
            clearCommandHandoffTracking(for: pane.id)
            // At first observation the transcript may already contain this turn.
            // Only a previously published reply is known to belong to the old one.
            pane.commandHandoffs.noteUserPromptSubmit(
                sessionID: pane.claudeSessionID, transcriptPath: pane.transcriptPath, existingLastTurnUUID: nil
            )
        }
    }

    private func nativeBackgroundIsRunning(_ pane: Pane) -> Bool {
        let turn = pane.nativeProgramTurn
        return turn.antigravityBackground || (!pane.agent.activeSubagents.isEmpty
            && (turn.stop == nil || turn.stop?.backgroundSubagentIDs?.isEmpty == false))
    }

    func releaseNativeCompletion(_ pane: Pane) {
        let turn = pane.nativeProgramTurn
        guard let completion = turn.pendingCompletion, !nativeBackgroundIsRunning(pane), pane.agent.usageLimitResets == nil,
              !pane.agent.isCompacting, !nativeCompletionAwaitsStop(pane) else { return }
        let isExit = pane.lastWords?.app == completion.app && pane.programApp == nil
        if isExit {
            guard let reporter = pane.lastWords, completion.foregroundGroup.map({ $0 == reporter.group }) ?? true,
                  nativeShellIsForeground(pane),
                  case .gone = ClaudeProcess.groupStatus(reporter.group) else { return }
        } else {
            guard pane.programApp == completion.app, pane.programGroup == pane.foregroundPID,
                  completion.foregroundGroup.map({ $0 == pane.programGroup }) ?? true else { return }
        }
        pane.nativeProgramTurn.pendingCompletion = nil
        applyProgramStatus(pane, completion, app: completion.app, nativeAgent: Self.nativeProgramAgent(completion.app),
                           finishedAfterExit: isExit)
    }

    private static let nativeStopGrace: TimeInterval = 3

    private func nativeCompletionAwaitsStop(_ pane: Pane) -> Bool {
        let turn = pane.nativeProgramTurn
        return pane.claudeSessionID != nil && (turn.expectsStop || turn.observedStart || pane.openHUDActivityID != nil)
            && turn.stop == nil && !turn.completionGraceExpired
    }

    private func deferNativeCompletion(_ pane: Pane, _ status: SurfaceView.ProgramStatus) -> Bool {
        let awaitingStop = nativeCompletionAwaitsStop(pane)
        guard awaitingStop || nativeBackgroundIsRunning(pane) || pane.agent.usageLimitResets != nil
                || pane.agent.isCompacting else { return false }
        let turn = pane.nativeProgramTurn
        guard turn.pendingCompletion == nil else { return true }
        pane.nativeProgramTurn.pendingCompletion = status
        if awaitingStop {
            // A missing Stop cannot hold the terminal result forever. Known background
            // work, compaction or usage limits still gate release after this deadline.
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.nativeStopGrace) { [weak self, weak pane] in
                guard let self, let pane, pane.nativeProgramTurn.id == turn.id,
                      pane.nativeProgramTurn.pendingCompletion == status else { return }
                pane.nativeProgramTurn.completionGraceExpired = true
                self.releaseNativeCompletion(pane)
            }
        }
        return true
    }

    private func registerNativeCommandHandoff(_ pane: Pane) {
        guard pane.agentKind == .claude, pane.agent.state == .done, !pane.failed,
              !pane.nativeProgramTurn.handoffRegistered, let stop = pane.nativeProgramTurn.stop else { return }
        pane.nativeProgramTurn.handoffRegistered = true
        noteCommandHandoffMainStop(
            for: pane, sessionID: stop.sessionID ?? pane.claudeSessionID,
            transcriptPath: stop.transcriptPath ?? pane.transcriptPath,
            expectedReply: stop.lastAssistantMessage, at: pane.lastReplyAt ?? ProcessInfo.processInfo.systemUptime
        )
        evaluateCommandHandoffsAfterHook(pane)
    }

    /// A program other than Codex reporting its state (OSC 7501 `state=…:app=<name>`): the
    /// pane's state, ring and one notification per wait come from it as from Codex's reports,
    /// with its name as the agent's. Status only: no session (no resume, History or Forget).
    /// A recognized native reporter can coexist with hooks for the same foreground job.
    /// A new state counts only from the pane's foreground job when that job is the program
    /// `app=` names (`ProgramReporter`): a file shown with `cat` can't name `cat`'s job as
    /// anything else. One exception: the reporter's last words (it reported and quit before lmux
    /// looked), once, from the same app after its job is gone.
    func otherProgramStatus(_ pane: Pane, _ s: SurfaceView.ProgramStatus) {
        let detachedReporter = s.state == .clear ? detachedNativeClearReporter(pane, s) : nil
        let app = s.app.isEmpty && s.state == .clear ? pane.programApp ?? detachedReporter ?? "" : s.app
        let nativeAgent = Self.nativeProgramAgent(app)
        let finishedAfterExit: Bool
        if nativeAgent != nil, let group = s.foregroundGroup, group != pane.foregroundPID || group <= 0 {
            guard group > 0, s.state == .done || s.state == .error else { return }
            let previous = pane.programApp.map { (app: $0, group: pane.programGroup) } ?? pane.lastWords
            guard previous?.app == app, previous?.group == group,
                  nativeShellIsForeground(pane),
                  case .gone = ClaudeProcess.groupStatus(group) else { return }
            finishedAfterExit = true
        } else {
            finishedAfterExit = false
        }
        if nativeAgent != nil {
            if let cutoff = pane.nativeInvalidatedAtNanos, let stamp = s.observedAtNanos {
                if stamp <= cutoff { return }
            } else {
                if let clearedAt = pane.hudClearedAt, s.at <= clearedAt { return }
                if let interruptedAt = pane.hudInterruptedAt, s.at <= interruptedAt { return }
            }
            if let startedAt = pane.nativeProgramTurn.startedAt, s.at < startedAt { return }
        }
        if s.state == .clear {
            let reporter = pane.programApp ?? detachedReporter
            guard app == reporter, fromReporter(pane, app: app, s.state) else { return }
            if Self.nativeProgramAgent(app) != nil {
                if Self.nativeProgramAgent(app) == .claude { clearClaudeShellWatch(pane) }
                invalidateNativeEvents(pane, at: s.observedAtNanos ?? clock_gettime_nsec_np(CLOCK_REALTIME))
            }
            log("program report: pane=\(pane.id.prefix(8)) \(app) clear")
            forgetProgramReport(pane)
            if pane.agent.state != .done { pane.agent = PaneAgent() }  // (a finished turn stays, as below)
            schedulePaneChrome(pane)
            return
        }
        guard !s.app.isEmpty, pane.codexReport == nil,
              !pane.runsClaude || nativeAgent == pane.agentKind || (nativeAgent != nil && !finishedAfterExit) else { return }
        // The same report again (a redraw, a retry printing its error twice): nothing new, nothing
        // to check. Unless the user answered meanwhile: then a `blocked` is the next ask.
        // (The same job's: a reporter restarted under the same name binds its new job.)
        var newAsk = nativeAgent == nil && s.state == .blocked && pane.programAnswered
        // A deferred done separates two identical reports even while the UI still shows work.
        let reportsWork = nativeAgent != nil && (s.state == .working || s.state == .blocked)
        let followsCompletion = reportsWork && pane.nativeProgramTurn.pendingCompletion != nil
        if !finishedAfterExit, s.state == pane.programReport, s.app == pane.programApp, s.kind == pane.programKind, !newAsk,
           !followsCompletion, pane.programGroup == pane.foregroundPID { return }
        guard finishedAfterExit || fromReporter(pane, app: s.app, s.state) else { return }
        if nativeAgent == .claude { clearClaudeShellWatch(pane) }
        if let nativeAgent {
            if finishedAfterExit {
                pane.lastWords = nil
                if pane.programApp == nil { stopNativeForegroundWatch(pane) }
                if pane.agent.state == .done { return }
            } else {
                if pane.programApp != s.app {
                    // Bind even when a special hook state holds the first status report.
                    pane.programApp = s.app
                    pane.agentKind = nativeAgent
                    pane.foregroundCache = nil
                    watchNativeForeground(pane)
                    schedulePaneChrome(pane)
                }
                if s.state == .done, deferNativeCompletion(pane, s) { return }
                if s.state == .idle, pane.nativeProgramTurn.pendingCompletion != nil { return }
                if pane.nativeProgramTurn.antigravityBackground, s.state == .idle { return }
            }
            if pane.agent.usageLimitResets != nil || pane.agent.isCompacting
                || (pane.agent.awaitingBackgroundSubagents && s.state != .done) { return }
            if reportsWork {
                if let pending = pane.nativeProgramTurn.pendingCompletion {
                    guard s.at > pending.at, nativeCompletionAwaitsStop(pane), !nativeBackgroundIsRunning(pane) else { return }
                    newAsk = s.state == .blocked
                    beginObservedNativeTurn(pane, at: s.at)
                } else if pane.agent.state == .done || pane.agent.state == .idle {
                    beginObservedNativeTurn(pane, at: s.at)
                }
            }
        }
        applyProgramStatus(pane, s, app: app, nativeAgent: nativeAgent, finishedAfterExit: finishedAfterExit, newAsk: newAsk)
    }

    private func detachedNativeClearReporter(_ pane: Pane, _ status: SurfaceView.ProgramStatus) -> String? {
        // SessionEnd may arrive before the reporter's own clear while it still owns the PTY.
        guard pane.programApp == nil, let reporter = pane.lastWords, Self.nativeProgramAgent(reporter.app) != nil,
              reporter.group > 0, status.foregroundGroup == reporter.group, pane.foregroundPID == reporter.group,
              status.app.isEmpty || status.app == reporter.app else { return nil }
        return reporter.app
    }

    private func applyProgramStatus(_ pane: Pane, _ s: SurfaceView.ProgramStatus, app: String,
                                    nativeAgent: AgentKind?, finishedAfterExit: Bool, newAsk: Bool = false) {
        log("program report: pane=\(pane.id.prefix(8)) \(s.app) \(s.state)\(s.kind.map { ":" + $0 } ?? "")")
        noteAgentActivity(pane)
        let was = pane.programReport
        if nativeAgent != nil, was == .blocked, s.state != .blocked {
            pane.nativeProgramTurn.endWait(at: s.at)
        }
        if pane.programApp != s.app { pane.foregroundCache = nil }  // (the header names it: see apply's chrome)
        pane.programApp = s.app
        pane.programReport = s.state
        pane.programKind = s.kind
        pane.programAnswered = false
        if let nativeAgent { pane.agentKind = nativeAgent }
        let state: PaneAgent.ProgramState
        var message: String?
        switch s.state {
        case .idle:
            state = .idle
            if nativeAgent != nil, pane.agent.state != .done {
                pane.nativeProgramTurn = NativeProgramTurn(startedAt: s.at)
            }
            pane.finishHUDActivity(pane.openHUDActivityID, at: s.at)
        case .working:
            state = .working
            if was != .working, was != .blocked {
                if pane.failed { pane.failed = false }
                if pane.alertDetail != nil { pane.alertDetail = nil }
            }
        case .blocked:
            switch s.kind {
            case "question": state = .blocked(.question); message = "\(s.app) has a question"
            case "auth": state = .blocked(.permission); message = "\(s.app) needs you to sign in"
            default:
                state = .blocked(.permission)
                message = (nativeAgent == nil ? nil : pane.nativeProgramTurn.permissionMessage) ?? "\(s.app) needs you"
            }
        case .done:
            state = .done
            if let nativeAgent {
                pane.nativeProgramTurn.reportedCompletion = s
                pane.nativeResultAgent = nativeAgent
                pane.finishHUDActivity(pane.openHUDActivityID, at: s.at)
            }
        case .error:
            if let nativeAgent { pane.nativeResultAgent = nativeAgent }
            if nativeAgent != nil, pane.nativeProgramTurn.failureNotification != nil { return }
            state = .error
        case .clear: state = .clear
        }
        let focused = isPaneFocused(pane)
        if nativeAgent == .claude { clearClaudeShellWatch(pane) }
        var agent = pane.agent
        if newAsk, case .needsInput = agent.state {
            // The last ask was answered: a state change of its own (`lmux wait` sees a new ask).
            agent.report(.working, focused: focused)
            pane.agent = agent
        }
        let reply = nativeAgent == nil ? nil : pane.nativeProgramTurn.stop?.lastAssistantMessage
        let t = agent.report(state, message: message, lastMessage: reply, focused: focused)
        if agent != pane.agent { pane.agent = agent }
        let turn = pane.nativeProgramTurn
        // A hook-bound Claude turn started by OSC can recover its state on timeout. Its
        // first main Stop may still reveal background children, so defer the notice.
        let deferCompletionNotification = nativeAgent == .claude && s.state == .done && t.alert != nil && !finishedAfterExit
            && turn.completionGraceExpired && !turn.expectsStop && turn.stop == nil
        let notification: UUID?
        if deferCompletionNotification {
            pane.nativeProgramTurn.completionNotificationDeferred = true
            notification = apply(nil, to: pane, focused: focused)
        } else if nativeAgent != nil, s.state == .done, let previous = turn.completionNotification {
            if let detail = reply.flatMap(Self.firstLine), model.updateNotification(previous, message: detail) {
                pane.alertDetail = detail
            }
            notification = apply(nil, to: pane, focused: focused)
        } else {
            notification = apply(t, to: pane, focused: focused)
        }
        if nativeAgent != nil, let notification {
            if s.state == .blocked { pane.nativeProgramTurn.permissionNotification = notification }
            if s.state == .done {
                pane.nativeProgramTurn.completionNotification = notification
                pane.nativeProgramTurn.completionNotificationDeferred = false
            }
            if s.state == .error { pane.nativeProgramTurn.failureNotification = notification }
        }
        if nativeAgent != nil { registerNativeCommandHandoff(pane) }
        if finishedAfterExit { forgetProgramReport(pane) }
    }

    /// The report came from the program `app` names: the pane's foreground job is that program
    /// (remembered as the reporter), or it is the reporter's last words, once: its job is gone,
    /// the shell has the terminal back (not the next job: `my-agent; cat notes` can't speak for
    /// it) and the words end a turn (a program that quit isn't working or waiting for anyone).
    private func fromReporter(_ pane: Pane, app: String, _ state: SurfaceView.ProgramStatus.State) -> Bool {
        let fg = pane.foregroundPID
        let argv = foregroundArgv(pane, fg)
        let nativeAgent = Self.nativeProgramAgent(app)
        let executable = switch nativeAgent {
        case .claude: "claude"
        case .agy: "agy"
        default: app
        }
        if let argv, ProgramReporter.namesItself(app, argv: argv) || ProgramReporter.namesItself(executable, argv: argv) {
            if state != .clear, let nativeAgent, pane.runsClaude {
                // The new reporter was identified in the foreground. A previous native
                // session cannot keep ownership after that program has left the foreground.
                let changesAgent = pane.agentKind != nativeAgent
                let hookGroup = pane.nativeHookGroup ?? (changesAgent ? pane.departedNativeGroup : nil)
                if let hookGroup, hookGroup > 0, hookGroup != fg,
                   pane.agentKind == .claude || pane.agentKind == .agy {
                    resetAfterClaude(pane, preservingNativeResult: pane.agent.state == .done)
                    pane.nativeHookGroup = nil
                } else if changesAgent {
                    return false
                }
            }
            if pane.programGroup != fg || pane.programExitWatch == nil || pane.programExitWatch?.isCancelled == true {
                if pane.programGroup != fg {
                    if pane.programApp.flatMap(Self.nativeProgramAgent) != nil
                        || pane.lastWords.map({ Self.nativeProgramAgent($0.app) != nil && $0.group != fg }) == true {
                        clearExitedProgramReport(pane)
                    }
                    pane.lastWords = nil
                }
                pane.programGroup = fg
                let member = ClaudeProcess.liveMember(ofGroup: fg) ?? fg
                if nativeAgent != nil, pane.nativeReporterShell == nil {
                    pane.nativeReporterShell = nativeReporterShell(ancestorOf: member)
                }
                watchReporterExit(pane, group: fg, member: member)
            }
            return true
        }
        let reporter: (app: String, group: pid_t)? = pane.programApp.map { ($0, pane.programGroup) } ?? pane.lastWords
        if Self.nativeProgramAgent(app) == nil, let (rApp, rGroup) = reporter, app == rApp, rGroup > 0, fg != rGroup,
           [.done, .error, .idle, .clear].contains(state), argv.map(ProgramReporter.isShell) == true,
           ClaudeProcess.liveMember(ofGroup: rGroup) == nil {
            pane.programGroup = -1  // (its last words: nothing after them counts)
            pane.lastWords = nil
            return true
        }
        ignoredProgramReports += 1
        if pane.programIgnoredLogged != fg {  // (once per job: a file full of reports is one line)
            pane.programIgnoredLogged = fg
            log("program report ignored: pane=\(pane.id.prefix(8)) \(app) \(state): not its foreground program")
        }
        return false
    }

    private func processInfo(_ pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    private func nativeReporterShell(ancestorOf reporter: pid_t) -> NativeReporterShell? {
        let session = getsid(reporter)
        let group = getpgid(reporter)
        guard session > 0, group > 0 else { return nil }
        var pid = reporter
        // The nearest enclosing shell outside the reporter's group can retake the terminal.
        while let info = processInfo(pid), info.pbi_ppid > 1,
              let parent = pid_t(exactly: info.pbi_ppid), parent != pid, getsid(parent) == session,
              let parentInfo = processInfo(parent) {
            let parentGroup = getpgid(parent)
            if parentGroup > 0, parentGroup != group, let argv = ClaudeProcess.commandLine(parent)?.argv,
               ProgramReporter.isShell(argv), ClaudeProcess.name(parent) != "login" {
                return NativeReporterShell(pid: parent, group: parentGroup,
                    startedSeconds: parentInfo.pbi_start_tvsec, startedMicroseconds: parentInfo.pbi_start_tvusec)
            }
            pid = parent
        }
        return nil
    }

    private func nativeShellIsForeground(_ pane: Pane) -> Bool {
        guard let shell = pane.nativeReporterShell, pane.foregroundPID == shell.group,
              let info = processInfo(shell.pid), getpgid(shell.pid) == shell.group,
              info.pbi_start_tvsec == shell.startedSeconds, info.pbi_start_tvusec == shell.startedMicroseconds,
              let argv = ClaudeProcess.commandLine(shell.pid)?.argv else { return false }
        return ProgramReporter.isShell(argv)
    }

    func invalidateProgramArgv(_ pane: Pane) {
        pane.programArgvWatch?.cancel()
        pane.programArgvWatch = nil
        pane.programArgvExec = nil
        pane.programArgv = nil
    }

    /// The foreground job's argv, looked up once per job. Looked at again when its leader execs
    /// (kqueue, no polling: a shell in front may be one that just forked the next job and hasn't
    /// exec'd it yet, the group is the job's already) and at a title change.
    func foregroundArgv(_ pane: Pane, _ fg: pid_t) -> [String]? {
        if let c = pane.programArgv, c.group == fg {
            if pane.programArgvExec?.didExec() == true {
                invalidateProgramArgv(pane)
            } else {
                return c.argv
            }
        }
        argvLookups += 1
        guard let pid = ClaudeProcess.representative(ofGroup: fg) else { return nil }
        invalidateProgramArgv(pane)
        // Register exec/exit watchers before reading argv so an execve cannot slip between read and watch.
        let probe = ProcExecProbe(pid: pid)
        let src = DispatchSource.makeProcessSource(identifier: pid, eventMask: [.exec, .exit], queue: .main)
        src.setEventHandler { [weak self, weak pane, weak src] in
            src?.cancel()
            if let pane, pane.programArgv?.group == fg { self?.invalidateProgramArgv(pane) }
        }
        src.resume()
        pane.programArgvWatch = src
        pane.programArgvExec = probe
        guard let argv = ClaudeProcess.commandLine(pid)?.argv else {
            invalidateProgramArgv(pane)
            return nil
        }
        pane.programArgv = (fg, argv)
        if !ClaudeProcess.alive(pid) { invalidateProgramArgv(pane) }  // (gone already: no event comes)
        return argv
    }

    /// The reporter's exit, from the kernel (no polling): its row doesn't stay running or waiting
    /// until the next title change. A moment later, so its last words (still in the pty) come first.
    private func watchReporterExit(_ pane: Pane, group: pid_t, member: pid_t) {
        pane.programExitWatch?.cancel()
        let src = DispatchSource.makeProcessSource(identifier: member, eventMask: .exit, queue: .main)
        let exited: () -> Void = { [weak self, weak pane, weak src] in
            guard let src, !src.isCancelled else { return }  // (once: a dead pid can also get the event)
            src.cancel()
            guard let self, let pane else { return }
            self.reconcileReporterExit(pane, group: group, source: src, after: self.reporterExitGrace)
        }
        src.setEventHandler(handler: exited)
        // Registration is asynchronous. The member might have gone before the kernel watch was installed.
        src.setRegistrationHandler {
            switch ClaudeProcess.groupStatus(group, preferring: member) {
            case .gone: exited()
            case .live(let current) where current != member: exited()
            default: break
            }
        }
        pane.programExitWatch = src
        src.resume()
    }

    /// A silent foreground change does not produce a title or a process-exit event.
    private func watchNativeForeground(_ pane: Pane) {
        guard pane.nativeForegroundWatch == nil else { return }
        let watch = DispatchSource.makeTimerSource(queue: .main)
        watch.schedule(deadline: .now() + .milliseconds(200), repeating: .milliseconds(200),
                       leeway: .milliseconds(50))
        var detachedForeground: pid_t?
        watch.setEventHandler { [weak self, weak pane] in
            guard let self, let pane, self.pane(id: pane.id) === pane else { return }
            let foreground = pane.foregroundPID
            if pane.programApp == nil {
                // Avoid re-reading an idle shell's process and argv after all results settle.
                // A retained completion can still become ready when the reporter exits.
                guard foreground != detachedForeground || pane.nativeProgramTurn.pendingCompletion != nil
                    || pane.nativeProgramTurn.completionNotificationDeferred else { return }
                detachedForeground = foreground
            } else {
                detachedForeground = nil
            }
            if foreground != pane.programGroup { self.programMayBeGone(pane) }
        }
        pane.nativeForegroundWatch = watch
        watch.resume()
    }

    private func stopNativeForegroundWatch(_ pane: Pane) {
        pane.nativeForegroundWatch?.cancel()
        pane.nativeForegroundWatch = nil
    }

    private func retainNativeLastWords(_ pane: Pane, _ reporter: (app: String, group: pid_t)) {
        pane.lastWords = reporter
        watchNativeForeground(pane)
    }

    private func releaseExitedNativeCompletion(_ pane: Pane) {
        guard let reporter = pane.lastWords, nativeShellIsForeground(pane),
              case .gone = ClaudeProcess.groupStatus(reporter.group) else { return }
        if pane.nativeProgramTurn.pendingCompletion != nil {
            pane.nativeProgramTurn.completionGraceExpired = true
            releaseNativeCompletion(pane)
        } else if pane.nativeProgramTurn.completionNotificationDeferred {
            var agent = pane.agent
            let focused = isPaneFocused(pane)
            let notice = takeDeferredCompletionNotice(pane, reply: nil, agent: &agent, focused: focused)
            if agent != pane.agent { pane.agent = agent }
            apply(notice, to: pane, focused: focused)
            forgetProgramReport(pane)
        }
    }

    /// An exited reporter's final PTY output can still be pending while the shell owns the pane.
    private func reconcileReporterExit(_ pane: Pane, group: pid_t, source: DispatchSourceProcess,
                                       after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak pane, weak source] in
            guard let self, let pane, let source, self.pane(id: pane.id) === pane,
                  pane.programGroup == group, pane.programExitWatch === source,
                  let app = pane.programApp else { return }
            switch ClaudeProcess.groupStatus(group) {
            case .live(let member):
                self.watchReporterExit(pane, group: group, member: member)
            case .gone:
                if Self.nativeProgramAgent(app) != nil {
                    self.detachNativeReporter(pane, app: app, group: group)
                } else {
                    self.clearExitedProgramReport(pane)
                    pane.lastWords = (app, group)
                }
            case .unknown:
                // Retry only after an inconclusive snapshot, backing off to avoid busy polling.
                self.reconcileReporterExit(pane, group: group, source: source, after: min(max(delay * 2, 0.25), 2))
            }
        }
    }

    func programMayBeGone(_ pane: Pane) {
        let foreground = pane.foregroundPID
        guard let app = pane.programApp else {
            if let previous = pane.lastWords, Self.nativeProgramAgent(previous.app) != nil,
               foreground > 0, foreground != previous.group {
                if nativeShellIsForeground(pane) {
                    releaseExitedNativeCompletion(pane)
                } else {
                    forgetProgramReport(pane)
                    if pane.agent.state != .done { pane.agent = PaneAgent() }
                }
            }
            return
        }
        let group = pane.programGroup
        let native = Self.nativeProgramAgent(app) != nil
        if native, foreground > 0, foreground != group {
            detachNativeReporter(pane, app: app, group: group)
            return
        }
        guard !ClaudeProcess.groupAlive(group) else { return }
        if native { detachNativeReporter(pane, app: app, group: group) }
        else { clearExitedProgramReport(pane) }
    }

    private func detachNativeReporter(_ pane: Pane, app: String, group: pid_t) {
        let foreground = pane.foregroundPID
        if (foreground <= 0 || foreground == group || nativeShellIsForeground(pane)),
           case .gone = ClaudeProcess.groupStatus(group) {
            forgetProgramReport(pane, preservingNativeTurn: true)
            retainNativeLastWords(pane, (app, group))
            releaseExitedNativeCompletion(pane)
            if pane.agent.state != .done, pane.nativeProgramTurn.pendingCompletion == nil { pane.agent = PaneAgent() }
        } else {
            clearExitedProgramReport(pane)
        }
    }

    /// A done turn stays after the reporter exits, while a running or waiting one ends.
    private func clearExitedProgramReport(_ pane: Pane) {
        log("program gone without a clear: pane=\(pane.id.prefix(8))")
        forgetProgramReport(pane)
        if pane.agent.state != .done { pane.agent = PaneAgent() }
    }

    func forgetProgramReport(_ pane: Pane, preservingNativeTurn: Bool = false) {
        if pane.programApp.flatMap(Self.nativeProgramAgent) != nil {
            pane.departedNativeGroup = pane.programGroup
        }
        pane.programApp = nil
        pane.programReport = nil
        pane.programKind = nil
        pane.programGroup = 0
        pane.programAnswered = false
        if !preservingNativeTurn {
            pane.nativeProgramTurn = NativeProgramTurn()
            pane.nativeReporterShell = nil
        }
        pane.lastWords = nil
        pane.programExitWatch?.cancel()
        pane.programExitWatch = nil
        stopNativeForegroundWatch(pane)
        pane.foregroundCache = nil
        schedulePaneChrome(pane)  // (the header named it)
    }

    func foregroundIs(_ pane: Pane, app: String) -> Bool {
        ClaudeProcess.representative(ofGroup: pane.foregroundPID).flatMap(ClaudeProcess.commandLine)
            .map { ProgramReporter.namesItself(app, argv: $0.argv) } == true
    }

    /// The pane is a shell again as far as its codex's own reports go.
    func forgetCodexReport(_ pane: Pane) {
        pane.codexReport = nil
        pane.codexTurnStartedAt = nil
        pane.codexTurnClaimed = nil
        pane.codexTurnReply = nil
        pane.codexAsk = nil
        pane.codexHeld = []
        if !pane.runsClaude {
            pane.hudActivity = nil
        }
    }

    func foregroundIsCodex(_ pane: Pane) -> Bool {
        ClaudeProcess.representative(ofGroup: pane.foregroundPID).flatMap(ClaudeProcess.commandLine)?
            .argv.contains(where: Self.isCodexArgument) == true
    }

    /// The pane's current turn, as a session from the shared server could be matched to it.
    func codexTurn(_ pane: Pane) -> CodexSessionBinder.Turn? {
        guard pane.codexReport != nil, let t = pane.codexTurnStartedAt else { return nil }
        return CodexSessionBinder.Turn(pane: pane.id, at: t, claimedAt: pane.codexTurnClaimed, clearedAt: pane.hudClearedAt)
    }

    func waitsForCodexSession(_ pane: Pane) -> Bool {
        !codexBinder.pending.isEmpty && codexTurn(pane).map(codexBinder.waits) == true
    }

    /// Held reports go on, oldest first: the ones up to `through` (their wait is over) and any
    /// once no waiting session could be this pane's.
    func releaseHeldCodexReports(_ pane: Pane, through: Date? = nil) {
        while let s = pane.codexHeld.first, through.map({ s.at <= $0 }) == true || !waitsForCodexSession(pane) {
            pane.codexHeld.removeFirst()
            applyProgramStatus(pane, s)
        }
    }

    /// Codex 0.166 runs sessions on one shared app-server (`features.daemon_auto_start`, on by
    /// default), started by the first codex and outliving it, and runs every session's hooks
    /// with that codex's environment: their LMUX_PANE_ID names the pane that started it, whoever
    /// asked. Such events go to the pane by session instead.
    func runsOnSharedCodexServer(_ e: HookEvent) -> Bool {
        guard let pid = e.claudePID else { return false }
        if let known = sharedCodexServers[pid] { return known }
        let shared = ClaudeProcess.commandLine(pid)?.argv.dropFirst().first == "app-server"
        if sharedCodexServers.count > 64 { sharedCodexServers = [:] }
        sharedCodexServers[pid] = shared
        return shared
    }

    /// The pane already bound to the session gets it. A session no pane has yet waits, from a
    /// turn start of its own, for the pane whose codex started a turn at that moment (its OSC
    /// 7501 report): bound only one to one (`CodexSessionBinder`), never a guess.
    func routeSharedCodex(_ e: HookEvent) {
        guard let sid = e.sessionID, !sid.isEmpty else { return }
        let now = Date()
        if let p = model.workspaces.flatMap(\.panes).first(where: { $0.agentKind == .codex && $0.claudeSessionID == sid }) {
            deliverSharedCodex(e, to: p, at: now)
            return
        }
        guard codexBinder.hold(e, at: now) else {
            log("codex shared server: \(e.name) session=\(sid) has no pane (not a turn start: not bound from it)")
            return
        }
        log("codex shared server: \(e.name) session=\(sid) waits for its pane")
        bindPendingCodexSessions()
    }

    var retiredTokensFile: URL { paths.stateDir.appendingPathComponent("codex-tokens") }

    func loadRetiredPaneTokens() {
        guard let d = try? Data(contentsOf: retiredTokensFile),
              let a = try? JSONSerialization.jsonObject(with: d) as? [[String]] else { return }
        retiredPaneTokens = a.compactMap { $0.count == 2 ? ($0[0], $0[1]) : nil }
    }

    /// Kept (0600, the last 256) for a shared app-server started from a pane that is gone: only
    /// panes that ran codex (the server's environment is that codex's).
    func retirePaneTokens(_ tokens: [(token: String, paneID: String)]) {
        guard !tokens.isEmpty else { return }
        let new = Set(tokens.map(\.token))
        retiredPaneTokens = Array((retiredPaneTokens.filter { !new.contains($0.token) } + tokens).suffix(256))
        if let d = try? JSONSerialization.data(withJSONObject: retiredPaneTokens.map { [$0.token, $0.paneID] }) {
            try? PrivateFile.replace(retiredTokensFile, d, mode: 0o600)
        }
    }

    /// How far apart a session's turn start and its pane's may be.
    nonisolated static let codexBindWindow: TimeInterval = 1.5

    func bindPendingCodexSessions() {
        guard !codexBinder.pending.isEmpty else { return }
        // Panes whose codex is still their foreground program.
        let turns = model.workspaces.flatMap(\.panes).compactMap { p in codexTurn(p).flatMap { foregroundIsCodex(p) ? $0 : nil } }
        let r = codexBinder.resolve(turns: turns, now: Date())
        // The next wait that will be over: looked at again then.
        if let next = r.next, codexBindCheck.map({ $0 > next }) ?? true {
            codexBindCheck = next
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, next.timeIntervalSinceNow)) { [weak self] in
                MainActor.assumeIsolated {
                    self?.codexBindCheck = nil
                    self?.bindPendingCodexSessions()
                }
            }
        }
        for u in r.unbound { log("codex session \(u.session) not bound: \(u.panes) panes started a turn then, or another session did") }
        for b in r.bound {
            guard let p = pane(id: b.pane) else { continue }
            log("codex session \(b.session) bound to pane=\(p.id.prefix(8))")
            // Pass the same matched activity through the whole batch. Later hooks can bind tools
            // and text, but only the initial bind carries the already recorded timing interval.
            let matchedOSCTurn = p.hudActivity.flatMap { activity in
                b.turnAt == activity.startedAt ? activity.id : nil
            }
            for e in b.events { deliverSharedCodex(e, to: p, at: b.since, matchedOSCTurn: matchedOSCTurn) }
        }
        for p in model.workspaces.flatMap(\.panes) where !p.codexHeld.isEmpty { releaseHeldCodexReports(p) }
    }

    /// A shared app-server's event (that came at `at`), as if the pane's own codex had run the hook.
    func deliverSharedCodex(_ event: HookEvent, to pane: Pane, at: Date, matchedOSCTurn: UUID? = nil) {
        var e = event
        if e.receivedAtNanos == nil { e.receivedAtNanos = UInt64(at.timeIntervalSince1970 * 1_000_000_000) }
        if [.sessionStart, .userPromptSubmit].contains(e.kind),
           pane.hudClearedAt.map({ hudEventTime(e) > $0 }) ?? true {
            pane.codexTurnClaimed = at
        }
        let fg = pane.foregroundPID
        if fg > 0 {
            e.claudePGID = fg
            e.claudePID = ClaudeProcess.representative(ofGroup: fg) ?? e.claudePID
        }
        e.claudeAncestorGroups = []
        handleHook(e, on: pane, matchedOSCTurn: matchedOSCTurn, sharedCodexDelivery: true)
    }

    /// Codex (0.166) runs its hooks from its app-server: a child of the pane's foreground codex in
    /// a process group of its own, so lmux-hook reports that process. It stands for the codex
    /// above it (whose argv `codex resume` replays, whose exit ends the session), never for a
    /// nested agent: those run under the app-server, so their first ancestor group isn't the pane's.
    func codexRunnerAsCodex(_ pane: Pane, _ e: HookEvent) -> HookEvent {
        guard e.agent == .codex, let pgid = e.claudePGID,
              let parentGroup = e.claudeAncestorGroups.first, parentGroup > 0, parentGroup != pgid else { return e }
        let fg = pane.foregroundPID
        guard fg == parentGroup else { return e }
        var e = e
        e.claudePGID = fg
        e.claudePID = ClaudeProcess.representative(ofGroup: fg) ?? e.claudePID
        return e
    }

    /// true: the hook ran in a claude started underneath the pane's foreground claude (its
    /// own group, the foreground group among its ancestors'). false: the foreground claude.
    /// nil: can't tell (an older lmux-hook, no pty yet, or a claude from elsewhere).
    func isNestedClaude(_ pane: Pane, _ e: HookEvent) -> Bool? {
        guard let pgid = e.claudePGID else { return nil }
        return isNestedClaude(pane, pgid: pgid, ancestorGroups: e.claudeAncestorGroups)
    }

    private func isNestedClaude(_ pane: Pane, pgid: Int32, ancestorGroups: [Int32]) -> Bool? {
        let fg = pane.foregroundPID
        guard fg > 0 else { return nil }
        if pgid == fg { return false }
        return ancestorGroups.contains(fg) ? true : nil
    }

    private func updateStatusLineBinding(for pane: Pane, previousSession: String?, event: HookEvent) {
        let boundSession = pane.claudeSessionID
        let sessionChanged = boundSession != previousSession
        let restarted = event.kind == .sessionStart && event.source != "compact"
        let previousBoundary = pane.statusLineBoundAtNanos
        if sessionChanged || restarted || event.agent != .claude {
            model.telemetryStore?.clearStatusLine(paneID: pane.id)
        }
        let eventAt = event.sentAtNanos.flatMap { $0 > 0 ? $0 : nil }
            ?? clock_gettime_nsec_np(CLOCK_REALTIME)
        if let previousBoundary, sessionChanged, boundSession == nil || event.agent != .claude {
            pane.statusLineBoundAtNanos = max(previousBoundary, eventAt)
        }
        guard event.agent == .claude, let boundSession, !boundSession.isEmpty,
              event.sessionID == boundSession, previousBoundary == nil || sessionChanged || restarted else { return }
        // Hook delivery can race a newer SessionStart or a user clearing the pane.
        pane.statusLineBoundAtNanos = max(previousBoundary ?? 0, eventAt)
    }

    /// `permission_mode` values (Claude Code 2.1; Codex sends default / bypassPermissions / dontAsk).
    static let permissionModes: Set<String> = ["default", "plan", "acceptEdits", "auto", "bypassPermissions", "dontAsk"]

    static func describe(_ r: NeedsInputReason, agent: AgentKind = .claude) -> String {
        switch r {
        case .permission: return "Permission"
        case .elicitation: return "Question from an MCP server"
        case .question: return "\(agent.displayName) has a question"
        case .planApproval: return "Plan ready for review"
        }
    }

    static func firstLine(_ s: String) -> String? {
        s.split(whereSeparator: \.isNewline).first.map { String($0.prefix(200)) }
    }

    static func body(_ a: AgentAlert, agent: AgentKind = .claude) -> String {
        switch a {
        case .needsInput(let r, let m): return "Needs input · " + (m ?? describe(r, agent: agent))
        case .done(let last): return "Done" + (last.flatMap(firstLine).map { " · " + $0 } ?? "")
        case .failed(let type): return "Failed" + (type.map { " · " + $0 } ?? "")
        }
    }

    static func kind(_ a: AgentAlert) -> String {
        switch a {
        case .needsInput: return "needsInput"
        case .done: return "done"
        case .failed: return "failed"
        }
    }
}

/// The single notification path (R14). Every post is recorded (tests read
/// `posted`); system notifications only outside headless mode.
@MainActor
public final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    public struct Posted: Equatable {
        public let title: String
        public let body: String
        public let paneID: String?
        public let kind: String
    }

    /// The last `cap` posts (tests read it); `postedCount` counts every one.
    public private(set) var posted: [Posted] = []
    public private(set) var postedCount = 0
    /// System notification sound: nil = silent, "default", or a sound name (settings).
    public var sound: String?
    static let cap = 50
    public var onActivate: ((String) -> Void)?
    private let postToSystem: Bool
    private var authorized: Bool?

    init(postToSystem: Bool) {
        // UNUserNotificationCenter needs a real app bundle.
        self.postToSystem = postToSystem && Bundle.main.bundleIdentifier != nil
        super.init()
        if self.postToSystem { UNUserNotificationCenter.current().delegate = self }
    }

    func post(title: String, body: String, paneID: String?, kind: String) {
        posted.append(Posted(title: title, body: body, paneID: paneID, kind: kind))
        postedCount += 1
        if posted.count > Self.cap { posted.removeFirst(posted.count - Self.cap) }
        guard postToSystem else { return }
        let center = UNUserNotificationCenter.current()
        let send = {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            if let s = self.sound { content.sound = s == "default" ? .default : UNNotificationSound(named: UNNotificationSoundName(s)) }
            if let paneID { content.userInfo = ["pane": paneID] }
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
        if authorized == true { send(); return }
        center.requestAuthorization(options: [.alert, .badge]) { ok, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.authorized = ok }
                if ok { send() }
            }
        }
    }

    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                                   didReceive response: UNNotificationResponse,
                                                   withCompletionHandler completionHandler: @escaping () -> Void) {
        let pane = response.notification.request.content.userInfo["pane"] as? String
        DispatchQueue.main.async {
            MainActor.assumeIsolated { if let pane { self.onActivate?(pane) } }
            completionHandler()
        }
    }

    /// Tests (headless: a system notification is never posted, so `didReceive` above never
    /// fires): simulate the user clicking the notification for `paneID`, exactly as that
    /// delegate call would — `onActivate?(paneID)`, which reopens the window and focuses it.
    public func simulateClick(paneID: String) {
        onActivate?(paneID)
    }

    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                                   willPresent notification: UNNotification,
                                                   withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // Posted only for panes the user isn't looking at, so show it even while lmux is frontmost.
        completionHandler([.banner, .list])
    }
}
