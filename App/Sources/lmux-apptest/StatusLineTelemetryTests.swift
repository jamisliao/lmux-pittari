// @feature: agent-hud.feature
// @scenario: 無法核對帳號時用量限於回報的 session
// @scenario: 切換帳號後等待新帳號的用量
// @scenario: 重新綁定後收到舊 session 的用量
// @scenario: 無法辨識目前的配額群組

import AppKit
import Darwin
import Foundation
import LmuxHooks
import LmuxTranscript
@testable import LmuxUI

@MainActor
func runStatusLineTelemetryTests() async -> Int32 {
    let r = Report()
    r.section = "statusline-telemetry"
    let c = makeController()
    let pane = c.model.workspaces[0].panes[0]
    let sibling = c.newWorkspace(select: false).panes[0]
    let store = c.model.telemetryStore!

    func bind(_ pane: Pane, session: String, source: String = "startup", sentAtNanos: UInt64? = nil) {
        var event = try! HookEvent(paneID: pane.id, payload: [
            "hook_event_name": "SessionStart", "source": source, "session_id": session
        ])
        event.claudePGID = pane.foregroundPID
        event.sentAtNanos = sentAtNanos
        c.handleHook(event)
    }

    let token = c.token(for: pane) ?? ""
    r.check("test pane has a socket token", !token.isEmpty)
    func report(_ session: String? = "current", token override: String? = nil) -> StatusLineMessage {
        StatusLineMessage(
            paneID: pane.id,
            token: override ?? token,
            sentAtNanos: clock_gettime_nsec_np(CLOCK_REALTIME),
            payload: .init(
                sessionID: session,
                sessionName: "  StatusLine title  ",
                effort: .init(level: "xhigh"),
                model: .init(displayName: "Official model"),
                contextWindow: .init(contextWindowSize: 200_000, usedPercentage: 25),
                rateLimits: .init(fiveHour: .init(usedPercentage: 38))
            )
        )
    }

    c.handleStatusLine(report())
    r.check("statusLine does not establish a Hook session", store.display(for: pane).rateLimits == nil)
    sibling.codexReport = .working
    let oscOnly = store.display(for: sibling)
    r.check("Codex OSC without a hook session displays Codex and its weekly quota period",
            oscOnly.agentKind == .codex && oscOnly.quotaProduct == .codex && oscOnly.model == "codex")
    sibling.codexReport = nil
    bind(pane, session: "current")
    bind(sibling, session: "other")
    c.handleStatusLine(report(nil))
    c.handleStatusLine(report("wrong"))
    c.handleStatusLine(report(token: "wrong-token"))
    r.check("quota requires a matching session and a valid current pane token", store.display(for: pane).rateLimits == nil)

    store.recordSnapshot(.init(model: "transcript-model", inputTokens: 777, outputTokens: 44,
                               cacheReadTokens: 900, estimatedCostUSD: 0.42), for: pane.id)
    let accepted = report()
    c.handleStatusLine(accepted)
    let display = store.display(for: pane)
    let footer = WindowFooterView.presentation(telemetry: display, git: nil)
    let trace = InspectorTraceView.presentation(for: display)
    r.check("official context wins while absent token and cost fields still use the transcript",
            footer.contextPercentText == "25%" && Double(trace.contextPercentText.dropLast()) == 25
            && display.model == "Official model" && display.inputTokens == 777
            && display.outputTokens == 44 && display.cacheReadTokens == 900 && display.estimatedCostUSD == 0.42)
    r.check("footer uses a cleaned StatusLine session name for the bound pane only",
            footer.sessionName == "StatusLine title" && store.display(for: sibling).sessionName == nil)
    r.check("footer uses reported reasoning effort only for the bound pane",
            footer.effortText == "Xhigh" && store.display(for: sibling).effortLevel == nil)
    let previousTitle = pane.titleState
    pane.titleState.setManualTitle("My pane title")
    r.check("footer honors a locally chosen title over the StatusLine name",
            store.display(for: pane).sessionName == "My pane title")
    pane.titleState = previousTitle
    r.check("quota is visible only in the bound session",
            display.rateLimits?.fiveHour?.usedPercentage == 38 && store.display(for: sibling).rateLimits == nil)

    pane.hookModel = "Claude hook model"
    pane.codexReport = .working
    let oscWithPriorClaude = store.display(for: pane)
    r.check("Codex OSC suppresses cached Claude model and usage while awaiting its own hook session",
            oscWithPriorClaude.agentKind == .codex && oscWithPriorClaude.model == "codex"
            && oscWithPriorClaude.rateLimits == nil && oscWithPriorClaude.inputTokens == 0)
    pane.codexReport = nil

    bind(pane, session: "current", source: "compact")
    r.check("compaction retains the current session quota", store.display(for: pane).rateLimits != nil)
    c.clearStatus(pane)
    c.handleStatusLine(accepted)
    r.check("clear rejects in-flight statusLine from the previous binding even with the same ID",
            store.display(for: pane).rateLimits == nil)

    c.handleStatusLine(report())
    let generationAfterClear = c.telemetryGeneration[pane.id, default: 0]
    let boundaryAfterClear = pane.statusLineBoundAtNanos
    let freshDisplay = store.display(for: pane)
    bind(pane, session: "current", sentAtNanos: accepted.sentAtNanos)
    r.check("a delayed same-session startup preserves a fresh post-clear status line",
            freshDisplay.model == "Official model" && freshDisplay.rateLimits?.fiveHour?.usedPercentage == 38
            && store.display(for: pane) == freshDisplay && pane.statusLineBoundAtNanos == boundaryAfterClear
            && c.telemetryGeneration[pane.id, default: 0] == generationAfterClear)
    bind(pane, session: "current", sentAtNanos: clock_gettime_nsec_np(CLOCK_REALTIME))
    r.check("a fresh same-session startup invalidates the previous status line",
            store.display(for: pane).rateLimits == nil
            && c.telemetryGeneration[pane.id, default: 0] != generationAfterClear)

    bind(pane, session: "next", source: "clear", sentAtNanos: clock_gettime_nsec_np(CLOCK_REALTIME))
    let nextLine = report("next")
    c.handleStatusLine(nextLine)
    let nextDisplay = store.display(for: pane)
    let nextGeneration = c.telemetryGeneration[pane.id, default: 0]
    bind(pane, session: "current", sentAtNanos: accepted.sentAtNanos)
    r.check("a delayed startup for the previous session cannot undo a current binding",
            pane.claudeSessionID == "next" && nextDisplay.rateLimits?.fiveHour?.usedPercentage == 38
            && store.display(for: pane) == nextDisplay
            && c.telemetryGeneration[pane.id, default: 0] == nextGeneration)
    c.handleStatusLine(report())
    r.check("old session cannot alter the new session's accepted quota", store.display(for: pane) == nextDisplay)
    bind(pane, session: "retired", source: "clear")
    c.handleStatusLine(report("next"))
    r.check("old session cannot repopulate quota or the session name after rebind",
            store.display(for: pane).rateLimits == nil && store.display(for: pane).sessionName == nil)
    bind(pane, session: "current", source: "resume")
    c.handleStatusLine(accepted)
    r.check("old quota stays invalid when a later binding reuses its session ID", store.display(for: pane).rateLimits == nil)
    bind(pane, session: "current", source: "resume", sentAtNanos: accepted.sentAtNanos - 1)
    c.handleStatusLine(accepted)
    r.check("a delayed session Hook cannot lower the quota's freshness boundary", store.display(for: pane).rateLimits == nil)

    // Queued SessionEnd + SessionStart both sent before the main thread handles them:
    // SessionEnd advances the boundary by its sender timestamp, not local receive time.
    bind(pane, session: "before-clear", source: "startup")
    let boundBeforeClear = pane.statusLineBoundAtNanos ?? clock_gettime_nsec_np(CLOCK_REALTIME)
    await sleepMs(10)
    let clearEndAt = boundBeforeClear + 1_000_000
    let clearStartAt = boundBeforeClear + 2_000_000
    var endBeforeClear = try! HookEvent(paneID: pane.id, payload: [
        "hook_event_name": "SessionEnd", "reason": "clear", "session_id": "before-clear"
    ])
    endBeforeClear.claudePGID = pane.foregroundPID
    endBeforeClear.sentAtNanos = clearEndAt
    c.handleHook(endBeforeClear)
    bind(pane, session: "after-clear", source: "clear", sentAtNanos: clearStartAt)
    r.check("queued SessionEnd before newer SessionStart still binds the new session",
            pane.claudeSessionID == "after-clear", "\(pane.claudeSessionID ?? "nil")")

    bind(pane, session: "next")

    let wire = HookClient.statusLineEnvelope(
        pane: pane.id,
        payload: Array(#"{"session_id":"next","model":{"display_name":"Wire model"},"context_window":{"used_percentage":29},"rate_limits":{"five_hour":{"used_percentage":46}}}"#.utf8),
        sentNanos: clock_gettime_nsec_np(CLOCK_REALTIME),
        token: token
    )
    if let socket = c.hookServer?.path, let wire {
        let sent = HookClient.send(wire, socketPath: socket)
        let arrived = await waitFor(5) { store.display(for: pane).model == "Wire model" }
        r.check("live socket carries official context and quota to the bound pane",
                sent && arrived && store.display(for: pane).contextPercent == 0.29
                && store.display(for: pane).rateLimits?.fiveHour?.usedPercentage == 46)
        let resetAt = Date().addingTimeInterval(-30)
        let partial = HookClient.statusLineEnvelope(
            pane: pane.id,
            payload: Array("""
            {"session_id":"next","rate_limits":{"five_hour":{"resets_at":\(resetAt.timeIntervalSince1970)},"seven_day":{"used_percentage":0}}}
            """.utf8),
            sentNanos: clock_gettime_nsec_np(CLOCK_REALTIME),
            token: token
        )
        let partialSent = partial.map { HookClient.send($0, socketPath: socket) } ?? false
        let partialArrived = await waitFor(5) { store.display(for: pane).rateLimits?.sevenDay?.usedPercentage == 0 }
        let windows = store.display(for: pane).rateLimits
        r.check("live socket retains reset-only expired window and genuine zero percent without a reset",
                partialSent && partialArrived
                && windows?.fiveHour?.usedPercentage == nil
                && abs(windows?.fiveHour?.resetsAt?.timeIntervalSince(resetAt) ?? 1) < 0.001
                && windows?.sevenDay?.resetsAt == nil)

        let nextReset = Date().addingTimeInterval(180)
        let invalidPercentage = HookClient.statusLineEnvelope(
            pane: pane.id,
            payload: Array("""
            {"session_id":"next","rate_limits":{"five_hour":{"used_percentage":-1,"resets_at":\(nextReset.timeIntervalSince1970)}}}
            """.utf8),
            sentNanos: clock_gettime_nsec_np(CLOCK_REALTIME),
            token: token
        )
        let invalidSent = invalidPercentage.map { HookClient.send($0, socketPath: socket) } ?? false
        let invalidArrived = await waitFor(5) {
            let delay = store.display(for: pane).rateLimits?.fiveHour?.resetsAt?.timeIntervalSince(nextReset)
            return abs(delay ?? 1) < 0.001
        }
        r.check("a negative reported percentage stays missing while its valid deadline is retained",
                invalidSent && invalidArrived && store.display(for: pane).rateLimits?.fiveHour?.usedPercentage == nil)

        func recordFiveHour(_ used: Double, reset: Date?) {
            c.handleStatusLine(StatusLineMessage(
                paneID: pane.id,
                token: token,
                sentAtNanos: clock_gettime_nsec_np(CLOCK_REALTIME),
                payload: .init(sessionID: "next", rateLimits: .init(
                    fiveHour: .init(usedPercentage: used, resetsAt: reset?.timeIntervalSince1970)
                ))
            ))
        }
        recordFiveHour(31, reset: nil)
        let withoutReset = store.display(for: pane).rateLimits?.fiveHour
        recordFiveHour(99, reset: resetAt)
        r.check("a partial Claude quota report does not let an older reset return",
                invalidArrived && withoutReset?.usedPercentage == 31 && withoutReset?.resetsAt == nil
                && store.display(for: pane).rateLimits?.fiveHour == withoutReset)
    } else {
        r.check("live socket available for statusLine test", false)
    }

    checkQuotaBindingScope(r)
    await checkCodexAuthStateQuotaSwitch(r, controller: c)
    checkAgentHUDClock(r)
    checkAgentHUDFooterLayout(r)
    await checkMountedAgentHUDFooter(r, controller: c)
    await checkAgentHUDTrace(r, controller: c)
    await checkCodexRolloutQuota(r, controller: c)
    await checkHUDChildTranscript(r, controller: c)
    await checkSessionDocuments(r, controller: c)
    await checkTurnTimingContinuity(r, controller: c)
    await checkAgentHUDWindow(r, controller: c)
    return finish(r, c)
}

@MainActor
private func checkQuotaBindingScope(_ r: Report) {
    let quota = AgentQuotaStore()
    func binding(_ session: String, generation: UInt64 = 1, account: String = "account", group: String = "group") -> AgentQuotaBinding {
        AgentQuotaBinding(provider: .codex, sessionID: session, generation: generation,
                          identity: .verifiedAccount(accountID: account, groupID: group))
    }
    func windows(_ percent: Double) -> AccountRateLimits {
        AccountRateLimits(sevenDay: .init(usedPercentage: percent))
    }
    let first = binding("first")
    let peer = binding("peer")
    let otherGroup = binding("other", group: "another-group")
    let groupUnknown = binding("unknown", group: "")
    let otherProvider = AgentQuotaBinding(
        provider: .claude, sessionID: "first", generation: 1,
        identity: .verifiedAccount(accountID: "account", groupID: "group")
    )
    quota.bind(paneID: "first", to: first)
    quota.bind(paneID: "peer", to: peer)
    quota.bind(paneID: "other", to: otherGroup)
    quota.bind(paneID: "unknown", to: groupUnknown)
    quota.bind(paneID: "other-provider", to: otherProvider)
    let accepted = quota.record(windows(48), paneID: "first", binding: first, reportedAtNanos: 200)
    r.check("verified account and quota group share a report without leaking to other groups",
            accepted && quota.limits(paneID: "peer", matching: peer)?.sevenDay?.usedPercentage == 48
            && quota.limits(paneID: "other", matching: otherGroup) == nil
            && quota.limits(paneID: "other-provider", matching: otherProvider) == nil)
    r.check("reports with an ambiguous group cannot attach to shared quota",
            !quota.record(windows(48), paneID: "unknown", binding: groupUnknown, reportedAtNanos: 201)
            && quota.limits(paneID: "unknown", matching: groupUnknown) == nil)
    let late = quota.record(windows(10), paneID: "peer", binding: peer, reportedAtNanos: 199)
    let duplicate = quota.record(windows(11), paneID: "peer", binding: peer, reportedAtNanos: 200)
    r.check("older and duplicate shared reports cannot rewind the displayed quota",
            !late && !duplicate && quota.limits(paneID: "first", matching: first)?.sevenDay?.usedPercentage == 48)
    let replaced = binding("first", generation: 2, account: "different-account")
    quota.bind(paneID: "first", to: replaced)
    let priorBinding = quota.record(windows(83), paneID: "first", binding: first, reportedAtNanos: 205)
    r.check("account switch invalidates the old binding without evicting independently bound peers",
            !priorBinding && quota.limits(paneID: "first", matching: replaced) == nil
            && quota.limits(paneID: "peer", matching: peer)?.sevenDay?.usedPercentage == 48)
    quota.bind(paneID: "peer", to: nil)
    let rebound = binding("first", generation: 3)
    quota.bind(paneID: "first", to: rebound)
    r.check("rejoining an account after its last pane cleared awaits a new quota report",
            quota.limits(paneID: "first", matching: rebound) == nil)
    let sessionOnly = AgentQuotaBinding(provider: .codex, sessionID: "session-only", generation: 1)
    quota.bind(paneID: "rollout", to: sessionOnly)
    let current = quota.record(windows(48), paneID: "rollout", binding: sessionOnly, reportedAtNanos: 200)
    quota.discardSessionReport(paneID: "rollout", binding: sessionOnly, through: 200)
    let replay = quota.record(windows(48), paneID: "rollout", binding: sessionOnly, reportedAtNanos: 200)
    r.check("ambiguous session quota clears previous display and resists cached replay",
            current && !replay && quota.limits(paneID: "rollout", matching: sessionOnly) == nil)
}

@MainActor
private func checkCodexAuthStateQuotaSwitch(_ r: Report, controller c: LmuxController) async {
    guard let store = c.model.telemetryStore else { return }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("codex-auth-quota-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    do {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fakeCodex = dir.appendingPathComponent("codex")
        // Not /bin/sh: it execs the real shell a moment later, and foregroundIsCodex is false meanwhile.
        try "#!/bin/bash\nwhile :; do sleep 1; done\n".write(to: fakeCodex, atomically: true, encoding: .utf8)
        chmod(fakeCodex.path, 0o755)
        let launch = dir.appendingPathComponent("launch.sh")
        try "#!/bin/bash\nset -m\n'\(fakeCodex.path)'\n".write(to: launch, atomically: true, encoding: .utf8)
        chmod(launch.path, 0o755)
        let rollout = dir.appendingPathComponent("rollout-auth-switch.jsonl")

        let ws = c.newWorkspace(select: false, program: launch.path)
        defer { c.closeWorkspace(ws) }
        guard let pane = ws.focusedPane else {
            r.check("Codex auth-state fixture pane available", false)
            return
        }
        let codexReady = await waitFor(5) { c.foregroundIsCodex(pane) }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func quotaLine(group: String, percent: Int, at time: Date, resetOffset: TimeInterval) -> String {
            let ts = iso.string(from: time)
            let reset = Int(Date().timeIntervalSince1970 + resetOffset)
            return #"{"timestamp":"\#(ts)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"\#(group)","primary":{"used_percent":\#(percent),"resets_at":\#(reset),"window_minutes":10080}}}}"# + "\n"
        }

        let initialTime = Date().addingTimeInterval(-1)
        let meta = #"{"type":"session_meta","payload":{"id":"codex-auth-session"}}"# + "\n"
        try Data((meta + quotaLine(group: "acct-old", percent: 29, at: initialTime, resetOffset: 7_200)).utf8).write(to: rollout)
        pane.agentKind = .codex
        pane.claudeSessionID = "codex-auth-session"
        pane.hudCodexQuotaSince = initialTime.addingTimeInterval(-5)
        pane.transcriptPath = rollout.path
        _ = await c.loadTurns(pane)
        let beforeAuth = store.display(for: pane).rateLimits?.sevenDay?.usedPercentage == 29

        // Formal Controller Codex auth-state event (account sign-in required)
        c.programStatus(pane, .init(state: .blocked, kind: "auth", app: "codex"))
        let hiddenOnAuth = store.display(for: pane).rateLimits == nil

        // Re-reading the same rollout without a post-auth report keeps quota hidden
        _ = await c.loadTurns(pane)
        let staysHiddenBeforeFreshReport = store.display(for: pane).rateLimits == nil

        // Appending a fresh post-auth rollout report (with an earlier reset time than the old account) restores quota
        let handle = try FileHandle(forWritingTo: rollout)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(quotaLine(group: "acct-new", percent: 61, at: Date().addingTimeInterval(2), resetOffset: 1_800).utf8))
        _ = await c.loadTurns(pane)
        let restoredAfterFreshReport = store.display(for: pane).rateLimits?.sevenDay?.usedPercentage == 61

        r.check("Codex auth-state event hides old quota until a fresh rollout report arrives",
                codexReady && beforeAuth && hiddenOnAuth && staysHiddenBeforeFreshReport && restoredAfterFreshReport,
                "ready=\(codexReady) before=\(beforeAuth) hidden=\(hiddenOnAuth) stays=\(staysHiddenBeforeFreshReport) restored=\(restoredAfterFreshReport)")
    } catch {
        r.check("Codex auth-state quota fixture succeeded", false, String(describing: error))
    }
}
