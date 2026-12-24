// @feature: agent-hud.feature
// @scenario: 在窄視窗保持主要資訊可讀
// @scenario: 切換終端機 tab 時顯示對應的活動
// @scenario: 同帳號的不同配額群組各自顯示用量
// @scenario: 操作 Inspector 時仍可查看來源 tab
// @scenario: 等待新事件時倒數從既有資料更新
import AppKit
import LmuxHooks
import LmuxTranscript
import SwiftUI
@testable import LmuxUI

@MainActor
func checkAgentHUDClock(_ report: Report) {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let clock = AgentHUDClock(now: start)
    clock.setWindowVisible(true, now: start)
    clock.setDemand(.init(expiresAt: start.addingTimeInterval(5)), for: .footer, now: start)
    clock.setDemand(.init(expiresAt: start.addingTimeInterval(5)), for: .trace, now: start)
    report.check("HUD starts one window clock for both visible surfaces", clock.isRunning && clock.now == start)
    clock.refresh(now: start.addingTimeInterval(5))
    report.check("HUD publishes the expiry tick and then stops",
                 clock.now == start.addingTimeInterval(5) && !clock.isRunning)
    clock.setWindowVisible(false, now: start.addingTimeInterval(6))
    clock.setDemand(.init(isTimingActivity: true), for: .trace, now: start.addingTimeInterval(6))
    report.check("HUD does not tick while the window is hidden", !clock.isRunning)
    clock.setWindowVisible(true, now: start.addingTimeInterval(25))
    report.check("HUD shows the current time immediately on restore", clock.now == start.addingTimeInterval(25) && clock.isRunning)
    clock.setDemand(.init(), for: .trace, now: start.addingTimeInterval(25))
    report.check("HUD stops when the last timing field is removed", !clock.isRunning)
}

@MainActor
func checkAgentHUDWindow(_ report: Report, controller: LmuxController) async {
    let c = controller
    guard let root = c.root, let window = c.window else {
        report.check("HUD has a mounted window", false)
        return
    }
    let initialSize = root.bounds.size
    let initialSidebar = c.model.sidebarWidth
    let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
    let workspace = c.newWorkspace()
    let fixtureDir = FileManager.default.temporaryDirectory.appendingPathComponent("hud-window-\(UUID().uuidString)")
    defer {
        c.closeWorkspace(workspace)
        c.model.sidebarWidth = initialSidebar
        window.setContentSize(initialSize)
        try? FileManager.default.removeItem(at: fixtureDir)
    }
    guard let first = workspace.focusedPane, let second = c.newTab(first, select: false),
          c.model.telemetryStore != nil else {
        report.check("HUD window fixtures are available", false)
        return
    }
    do {
        try FileManager.default.createDirectory(at: fixtureDir, withIntermediateDirectories: true)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let reportedAt = iso.string(from: now)
        for (index, pane) in [first, second].enumerated() {
            let session = "hud-\(index)"
            let rollout = fixtureDir.appendingPathComponent("rollout-hud-window-\(index).jsonl")
            let reset = Int(now.timeIntervalSince1970) + (index == 0 ? 180 : 320)
            let percent = index == 0 ? 31 : 72
            let modelName = index == 0 ? "First HUD model" : "Second HUD model"
            let meta = #"{"type":"session_meta","payload":{"id":"\#(session)"}}"# + "\n"
            let ctx = #"{"type":"turn_context","payload":{"model":"\#(modelName)"}}"# + "\n"
            let quotaLine = #"{"timestamp":"\#(reportedAt)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"hud-group-\#(index)","primary":{"used_percent":\#(percent),"resets_at":\#(reset),"window_minutes":10080}}}}"# + "\n"
            try Data((meta + ctx + quotaLine).utf8).write(to: rollout)

            pane.agentKind = .codex
            pane.claudeSessionID = session
            pane.hudCodexQuotaSince = now.addingTimeInterval(-60)
            pane.startHUDActivity(at: now.addingTimeInterval(-30))
            pane.transcriptPath = rollout.path
            var agent = pane.agent
            var toolEvent = try HookEvent(paneID: pane.id, payload: [
                "hook_event_name": "PreToolUse", "session_id": session,
                "tool_name": index == 0 ? "Read" : "Edit", "tool_use_id": "hud-tool-\(index)"
            ])
            toolEvent.agent = .codex
            agent.handle(toolEvent, focused: false)
            if index == 1 {
                var childStart = try HookEvent(paneID: pane.id, payload: [
                    "hook_event_name": "SubagentStart", "session_id": session,
                    "agent_id": "mounted-child", "agent_type": "Mounted child"
                ])
                childStart.agent = .codex
                childStart.sentAtNanos = UInt64(now.addingTimeInterval(-20).timeIntervalSince1970) * 1_000_000_000
                agent.handle(childStart, focused: false)
            }
            pane.agent = agent
            _ = await c.loadTurns(pane)
        }
    } catch {
        report.check("HUD rollout window fixtures are available", false, String(describing: error))
        return
    }
    func inspectorHas(_ text: String) -> Bool { traceTexts(in: root.rightInspectorHost).contains(text) }
    func footerHas(_ text: String) -> Bool { traceTexts(in: root.footerHost).contains { $0.contains(text) } }
    window.setContentSize(NSSize(width: 1260, height: 900))
    c.selectTab(first)
    c.showInspectorTab(.trace)
    let firstMatches = await waitFor(2) {
        root.hudClock.refresh(now: now)
        return inspectorHas("Read") && inspectorHas("31%") && inspectorHas("3:00")
            && footerHas("First HUD model") && footerHas("31% 3:00")
    }
    c.selectTab(second)
    let secondMatches = await waitFor(2) {
        root.hudClock.refresh(now: now)
        return inspectorHas("Edit") && inspectorHas("72%") && inspectorHas("5:20")
            && footerHas("Second HUD model") && footerHas("72% 5:20")
    }
    report.check("mounted HUD switches tool and quota group with the terminal tab", firstMatches && secondMatches
                 && !inspectorHas("31%") && !inspectorHas("3:00") && !footerHas("First HUD model"),
                 "first=\(firstMatches) second=\(secondMatches)")

    let inspector = root.rightInspectorHost
    await click(inspector, at: NSPoint(x: inspector.bounds.midX, y: inspector.bounds.midY))
    let traceOwnsFocus = (window.firstResponder as? NSView).map { $0.isDescendant(of: inspector) } == true
    report.check("Trace receives keyboard focus without changing the terminal source",
                 traceOwnsFocus && c.model.hudPane === second && inspectorHas("Edit") && inspectorHas("72%"),
                 "responder=\(String(describing: window.firstResponder))")

    do {
        let service = c.model.gitDiffService
        let beforeRefresh = service.processLaunchCount
        service.refresh(cwd: fixtureDir.path, immediate: true)
        let launched = await waitFor(2) { !service.isLoading && service.processLaunchCount > beforeRefresh }
        let oldLaunches = service.processLaunchCount
        let oldAttempts = await c.transcripts.readAttempts()
        root.hudClock.refresh(now: now)
        let originalTick = await waitFor(0.5) {
            inspectorHas("5:20") && inspectorHas("耗時 0:20") && footerHas("72% 5:20")
        }
        let nextTick = await waitFor(3) {
            let elapsed = root.hudClock.now.timeIntervalSince(now)
            guard elapsed >= 1 else { return false }
            let countdown = AgentHUDText.duration((320 - elapsed).rounded(.up))
            let childElapsed = AgentHUDText.duration(20 + elapsed)
            let turnElapsed = AgentHUDText.duration(30 + elapsed)
            return inspectorHas(countdown) && inspectorHas("耗時 \(childElapsed)")
                && footerHas("72% \(countdown)") && footerHas(turnElapsed)
        }
        let nextAttempts = await c.transcripts.readAttempts()
        report.check("both mounted HUD surfaces tick without transcript reads or Git launches",
                     launched && originalTick && nextTick && oldAttempts == nextAttempts
                     && oldLaunches == service.processLaunchCount)

        let previewFile = fixtureDir.appendingPathComponent("hud-preview.md")
        try "# Preview fixture\n".write(to: previewFile, atomically: true, encoding: .utf8)
        let previewOnly = c.newWorkspace()
        if let terminal = previewOnly.focusedPane, let preview = c.newPreviewTab(previewFile, after: terminal) {
            c.closePane(terminal)
            let cleared = await waitFor(1) { !footerHas("Second HUD model") && !inspectorHas("72%") }
            report.check("switching to a preview-only workspace clears the HUD source",
                         cleared && c.model.hudPane == nil && previewOnly.focusedPane === preview)
        } else {
            report.check("switching to a preview-only workspace clears the HUD source", false)
        }
        c.closeWorkspace(previewOnly)
        c.select(workspace, focusing: second)
        c.showInspectorTab(.trace)
    } catch {
        report.check("HUD I/O verification fixtures are available", false, String(describing: error))
    }

    func scrollView(in view: NSView) -> NSScrollView? {
        (view as? NSScrollView) ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }
    func quotaFrame(in node: AnyObject, depth: Int = 0) -> NSRect? {
        guard depth < 20 else { return nil }
        if traceNodeTexts(node).contains("72%") {
            return (node as? NSAccessibilityElementProtocol)?.accessibilityFrame()
        }
        return (node.accessibilityChildren?() ?? []).lazy.compactMap {
            quotaFrame(in: $0 as AnyObject, depth: depth + 1)
        }.first
    }
    func traceHasKeyboardFocus() -> Bool {
        (window.firstResponder as? NSView).map { $0.isDescendant(of: inspector) } == true
    }
    for sidebarWidth in [260.0, 400.0] {
        c.model.sidebarVisible = true
        c.model.sidebarWidth = sidebarWidth
        window.setContentSize(NSSize(width: 600, height: 360))
        c.showInspectorTab(.trace)
        root.layoutSubtreeIfNeeded()
        report.check("minimum window preserves a usable Trace with \(Int(sidebarWidth))pt sidebar",
                     !inspector.isHidden && inspector.frame.width >= 240
                     && footerHas("Second HUD model") && inspectorHas("72%"))
        let entered = await waitFor(2) {
            // SwiftUI registers its key views on the run loop after the resize and tab switch.
            inspector.layoutSubtreeIfNeeded()
            window.recalculateKeyViewLoop()
            guard let terminal = second.surface else { return false }
            c.focusCurrent()
            guard window.firstResponder === terminal else { return false }
            var keyView: NSView = terminal
            var visited = Set([ObjectIdentifier(terminal)])
            // An editable field uses a shared field editor as its first responder.
            // Continue from the actual key view so that editor cannot trap traversal offscreen.
            while let next = keyView.nextValidKeyView, visited.insert(ObjectIdentifier(next)).inserted {
                window.selectKeyView(following: keyView)
                if traceHasKeyboardFocus() { return true }
                keyView = next
            }
            return false
        }
        report.check("keyboard traversal enters Trace at minimum width",
                     entered && c.model.hudPane === second, "responder=\(String(describing: window.firstResponder))")

        if let scroll = scrollView(in: inspector), let document = scroll.documentView {
            let clip = scroll.contentView
            func quotaVisible() -> Bool {
                inspector.layoutSubtreeIfNeeded()
                let viewport = window.convertToScreen(clip.convert(clip.bounds, to: nil))
                return quotaFrame(in: inspector).map { !$0.isEmpty && viewport.contains($0) } ?? false
            }
            func scrollTo(_ y: CGFloat) async {
                clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
                scroll.reflectScrolledClipView(clip)
                await sleepMs(20)
            }
            let bottom = max(0, document.frame.height - clip.bounds.height)
            await scrollTo(0)
            let startsAtBottom = quotaVisible()
            if startsAtBottom { await scrollTo(bottom) }
            let before = clip.bounds.origin
            let initiallyHidden = !quotaVisible()
            for step in 1...12 where !quotaVisible() {
                let distance = bottom * CGFloat(step) / 12
                await scrollTo(startsAtBottom ? bottom - distance : distance)
            }
            report.check("scrolling the narrow Trace brings the quota into view",
                         initiallyHidden && quotaVisible() && clip.bounds.origin != before,
                         "before=\(before) after=\(clip.bounds.origin) range=\(bottom) "
                         + "quota=\(String(describing: quotaFrame(in: inspector)))")
        } else {
            report.check("scrolling the narrow Trace brings the quota into view", false, "no native scroll document")
        }
        window.setContentSize(NSSize(width: 1260, height: 900))
        root.layoutSubtreeIfNeeded()
        report.check("widening with Trace open restores the configured sidebar width",
                     !inspector.isHidden && abs(root.sidebarHost.frame.width - (sidebarWidth - 1)) < 1)
    }

    let clock = root.hudClock
    // Leave quota as the Footer's only timing demand.
    second.finishHUDActivity(second.openHUDActivityID, at: now)
    window.setContentSize(NSSize(width: 600, height: 360))
    root.layoutSubtreeIfNeeded()
    let narrowTraceTicks = await waitFor(2) { clock.isRunning && inspectorHas("72%") }
    c.showInspectorTab(.digest)
    let switchedAt = Date()
    let narrowFooterTicks = await waitFor(2) {
        clock.isRunning && clock.now >= switchedAt && footerHas("72%") && !inspectorHas("72%")
    }
    let widenedAt = Date()
    window.setContentSize(NSSize(width: 1260, height: 900))
    root.layoutSubtreeIfNeeded()
    let wideFooterTicks = await waitFor(2) { clock.isRunning && clock.now >= widenedAt && footerHas("72%") }
    report.check("mounted clock keeps the narrow Footer quota ticking after switching Inspector tabs",
                 narrowTraceTicks && narrowFooterTicks && wideFooterTicks,
                 "trace=\(narrowTraceTicks) footer=\(narrowFooterTicks) widened=\(wideFooterTicks)")

    c.showInspectorTab(.trace)
    _ = await waitFor(2) { inspectorHas("72%") }
    let previousVisibility = c.windowShownOverride
    c.windowShownOverride = false
    c.windowDidMiniaturize(Notification(name: NSWindow.didMiniaturizeNotification, object: window))
    let minimizedClock = clock.now
    let stoppedWhileMinimized = !clock.isRunning
    await sleepMs(100)
    let stayedStopped = !clock.isRunning && clock.now == minimizedClock
    let restoredAt = Date()
    c.windowShownOverride = previousVisibility
    c.windowDidDeminiaturize(Notification(name: NSWindow.didDeminiaturizeNotification, object: window))
    let restored = await waitFor(2) {
        let remaining = now.addingTimeInterval(320).timeIntervalSince(clock.now)
        return clock.isRunning && clock.now >= restoredAt && inspectorHas(AgentHUDText.duration(remaining.rounded(.up)))
    }
    report.check("mounted clock pauses while minimized and refreshes the Trace countdown on restore",
                 stoppedWhileMinimized && stayedStopped && restored,
                 "stopped=\(stoppedWhileMinimized) frozen=\(stayedStopped) restored=\(restored)")

    c.toggleInspector()
    root.layoutSubtreeIfNeeded()
    _ = await waitFor(1) { window.firstResponder === second.surface }
    report.check("closing Trace returns focus to the chosen terminal", window.firstResponder === second.surface)

}

@MainActor
func checkHUDChildTranscript(_ report: Report, controller c: LmuxController) async {
    let workspace = c.newWorkspace(select: false)
    defer { c.closeWorkspace(workspace) }
    guard let pane = workspace.focusedPane, let store = c.model.telemetryStore else { return }
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("hud-child-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: base) }
    let session = "hud-parent"
    let parent = base.appendingPathComponent("\(session).jsonl")
    let folder = base.appendingPathComponent("\(session)/subagents")
    let child = folder.appendingPathComponent("agent-finished.jsonl")
    do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: parent)
        let line = #"{"type":"assistant","sessionId":"hud-parent","agentId":"finished","message":{"id":"hud-message","model":"fixture","usage":{"input_tokens":19,"output_tokens":7}}}"#
        try Data((line + "\n").utf8).write(to: child)
        func hook(_ name: String, childID: String? = nil, childPath: String? = nil, sentAt: Date? = nil) throws {
            var fields: [String: Any] = ["hook_event_name": name, "session_id": session, "transcript_path": parent.path]
            fields["agent_id"] = childID
            fields["agent_transcript_path"] = childPath
            var event = try HookEvent(paneID: pane.id, payload: fields)
            event.claudePGID = pane.foregroundPID
            event.sentAtNanos = sentAt.map { UInt64($0.timeIntervalSince1970 * 1_000_000_000) }
            c.handleHook(event)
        }
        try hook("SessionStart")
        try hook("UserPromptSubmit")
        try hook("SubagentStart", childID: "finished")
        try hook("SubagentStart", childID: "running")
        let before = store.display(for: pane).runningSubagentCount
        try hook("SubagentStop", childID: "finished", childPath: child.path)
        let usageArrived = await waitFor(2) {
            store.display(for: pane).subagentActivities.first(where: { $0.id == "finished" })?.outputTokens == 7
        }
        let display = store.display(for: pane)
        let ended = display.subagentActivities.first { $0.id == "finished" }
        report.check("real child Hook reads only attributed usage and reduces the HUD count",
                     usageArrived && before == 2 && display.runningSubagentCount == 1
                     && ended?.inputTokens == 19 && ended?.isRunning == false)

        // F5: Failed child transcript read (file not yet available) can be retried by a later SubagentStop
        let delayedChild = folder.appendingPathComponent("agent-retry.jsonl")
        try hook("SubagentStart", childID: "retry")
        try hook("SubagentStop", childID: "retry", childPath: delayedChild.path)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            c.transcripts.queue.async { cont.resume() }
        }
        let readCleared = await waitFor(1) { pane.hudChildReads["retry"] == nil }
        let missingBeforeRetry = readCleared && store.display(for: pane).subagentActivities.first(where: { $0.id == "retry" })?.inputTokens == nil
        let retryLine = #"{"type":"assistant","sessionId":"hud-parent","agentId":"retry","message":{"id":"hud-retry","model":"fixture","usage":{"input_tokens":31,"output_tokens":11}}}"#
        try Data((retryLine + "\n").utf8).write(to: delayedChild)
        try hook("SubagentStop", childID: "retry", childPath: delayedChild.path)
        let retryArrived = await waitFor(2) {
            store.display(for: pane).subagentActivities.first(where: { $0.id == "retry" })?.outputTokens == 11
        }
        let retried = store.display(for: pane).subagentActivities.first { $0.id == "retry" }
        report.check("a subsequent SubagentStop retries a child transcript that was unavailable on first read",
                     missingBeforeRetry && retryArrived && retried?.inputTokens == 31 && retried?.outputTokens == 11,
                     "missing=\(missingBeforeRetry) arrived=\(retryArrived)")

        let missedStop = folder.appendingPathComponent("agent-running.jsonl")
        let attributed = [
            #"{"type":"user","sessionId":"hud-parent","agentId":"running","timestamp":"2026-12-02T00:00:00.000Z"}"#,
            #"{"type":"assistant","sessionId":"hud-parent","agentId":"running","timestamp":"2026-12-02T00:00:09.000Z","message":{"id":"run","usage":{"input_tokens":8,"output_tokens":5}}}"#
        ]
        try Data(attributed.joined(separator: "\n").utf8).write(to: missedStop)
        try Data(#"{"agentType":"Explore"}"#.utf8).write(to: folder.appendingPathComponent("agent-running.meta.json"))
        try hook("Stop")
        let recovered = await waitFor(2) {
            let row = store.display(for: pane).subagentActivities.first { $0.id == "running" }
            return row?.name == "Explore" && row?.isRunning == false && row?.elapsed(at: Date()) == 9
                && row?.inputTokens == 8 && row?.outputTokens == 5
        }
        report.check("parent Stop fills a completed child's name, observed timing, and usage from its transcript", recovered)

        try hook("SubagentStop", childID: "internal-stop")
        let completionOnly = folder.appendingPathComponent("agent-completion-only.jsonl")
        let completionLine = #"{"type":"assistant","sessionId":"hud-parent","agentId":"completion-only","message":{"id":"completed","usage":{"input_tokens":4,"output_tokens":2}}}"#
        try Data(completionLine.utf8).write(to: completionOnly)
        try hook("SubagentStop", childID: "completion-only", childPath: completionOnly.path)
        let verified = await waitFor(2) {
            store.display(for: pane).subagentActivities.first { $0.id == "completion-only" }?.outputTokens == 2
        }
        report.check("unpaired Claude stops stay out of the Inspector unless a child transcript confirms attribution",
                     verified && !store.display(for: pane).subagentActivities.contains { $0.id == "internal-stop" })

        let liveChild = folder.appendingPathComponent("agent-live.jsonl")
        let liveTurn1 = #"{"type":"assistant","sessionId":"hud-parent","agentId":"live","message":{"id":"live-1","model":"fixture","usage":{"input_tokens":5,"output_tokens":13}}}"#
        try Data((liveTurn1 + "\n").utf8).write(to: liveChild)
        try hook("SubagentStart", childID: "live")
        try hook("PreToolUse", childID: "live")
        let liveFirst = await waitFor(2) {
            let row = store.display(for: pane).subagentActivities.first { $0.id == "live" }
            return row?.isRunning == true && row?.inputTokens == 5 && row?.outputTokens == 13
        }
        let liveTurn2 = #"{"type":"assistant","sessionId":"hud-parent","agentId":"live","message":{"id":"live-2","model":"fixture","usage":{"input_tokens":7,"output_tokens":21}}}"#
        try Data(([liveTurn1, liveTurn2].joined(separator: "\n") + "\n").utf8).write(to: liveChild)
        try hook("PostToolUse", childID: "live")
        let liveUpdated = await waitFor(2) {
            let row = store.display(for: pane).subagentActivities.first { $0.id == "live" }
            return row?.isRunning == true && row?.inputTokens == 12 && row?.outputTokens == 34
        }
        let liveGate = DispatchSemaphore(value: 0)
        c.transcripts.queue.async { liveGate.wait() }
        try hook("PreToolUse", childID: "live")
        let liveTurn3 = #"{"type":"assistant","sessionId":"hud-parent","agentId":"live","message":{"id":"live-3","model":"fixture","usage":{"input_tokens":3,"output_tokens":6}}}"#
        try Data(([liveTurn1, liveTurn2, liveTurn3].joined(separator: "\n") + "\n").utf8).write(to: liveChild)
        try hook("SubagentStop", childID: "live", childPath: liveChild.path)
        liveGate.signal()
        let liveFinal = await waitFor(2) {
            let row = store.display(for: pane).subagentActivities.first { $0.id == "live" }
            return row?.isRunning == false && row?.inputTokens == 15 && row?.outputTokens == 40
        }
        report.check("running Claude subagent refreshes token usage on tool hooks and SubagentStop supersedes in-flight live reads",
                     liveFirst && liveUpdated && liveFinal,
                     "first=\(liveFirst) updated=\(liveUpdated) final=\(liveFinal)")
        let beforeClear = Date().addingTimeInterval(-1)
        c.clearStatus(pane)
        try hook("SubagentStart", childID: "sent-before-clear", sentAt: beforeClear)
        try hook("SubagentStop", childID: "completed-before-clear", sentAt: beforeClear)
        let stayedClear = store.display(for: pane).subagentActivities.isEmpty
        let afterClear = (pane.hudClearedAt ?? Date()).addingTimeInterval(0.01)
        try hook("SubagentStart", childID: "fresh-after-clear", sentAt: afterClear)
        report.check("Clear Status discards in-flight child work but accepts a fresh child",
                     stayedClear && store.display(for: pane).subagentActivities.map(\.id) == ["fresh-after-clear"])
    } catch {
        report.check("child transcript fixture succeeded", false, String(describing: error))
    }
}

@MainActor
func checkCodexRolloutQuota(_ report: Report, controller: LmuxController) async {
    let c = controller
    let workspace = c.newWorkspace(select: false)
    defer { c.closeWorkspace(workspace) }
    guard let pane = workspace.focusedPane, let store = c.model.telemetryStore else { return }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("rollout-hud-\(UUID().uuidString).jsonl")
    defer { try? FileManager.default.removeItem(at: file) }
    pane.agentKind = .codex
    pane.claudeSessionID = "rollout-hud-session"
    pane.transcriptPath = file.path
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let meta = #"{"type":"session_meta","payload":{"id":"rollout-hud-session"}}"# + "\n"
    func event(group: String, percent: Int, time: Date, resetAt: Date? = nil) -> String {
        let at = iso.string(from: time)
        let reset = Int((resetAt ?? Date().addingTimeInterval(3_600)).timeIntervalSince1970)
        return #"{"timestamp":"\#(at)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"\#(group)","primary":{"used_percent":\#(percent),"resets_at":\#(reset),"window_minutes":10080}}}}"# + "\n"
    }
    do {
        let old = Date().addingTimeInterval(1)
        let currentReset = old.addingTimeInterval(3_600)
        let current = event(group: "weekly", percent: 21, time: old, resetAt: currentReset)
        let stale = event(group: "weekly", percent: 99, time: old.addingTimeInterval(0.5), resetAt: old)
        try Data((meta + stale).utf8).write(to: file)
        let before = await c.transcripts.readAttempts()
        _ = await c.loadTurns(pane)
        let sawPreviousWindow = store.display(for: pane).rateLimits?.sevenDay?.usedPercentage == 99
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(current.utf8))
        _ = await c.loadTurns(pane)
        let after = await c.transcripts.readAttempts()
        report.check("a newer Codex quota window supersedes the previous window despite an earlier report time",
                     sawPreviousWindow && store.display(for: pane).rateLimits?.sevenDay?.usedPercentage == 21
                         && after[1] > before[1])
        c.clearStatus(pane)
        pane.hudCodexQuotaSince = old.addingTimeInterval(1)
        let tokenOnly = #"{"type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":470,"cached_input_tokens":110,"output_tokens":17}}}}"# + "\n"
        try handle.write(contentsOf: Data(tokenOnly.utf8))
        c.scheduleTelemetryRefresh(pane, delay: 0)
        let tokenAppendRead = await waitFor(2) { store.display(for: pane).outputTokens == 17 }
        let afterTokenAppend = store.display(for: pane)
        report.check("a same-path token-only append after rebinding leaves old Codex quota cleared",
                     tokenAppendRead && afterTokenAppend.inputTokens == 360 && afterTokenAppend.cacheReadTokens == 110
                         && afterTokenAppend.rateLimits == nil)
        let fresh = old.addingTimeInterval(2)
        try handle.write(contentsOf: Data(event(group: "other", percent: 87, time: fresh).utf8))
        _ = await c.loadTurns(pane)
        report.check("a fresh group after rebinding is independent of the previous group",
                     store.display(for: pane).rateLimits?.sevenDay?.usedPercentage == 87)

        // F4: Same-timestamp later line in the same rollout updates quota via byte offset tie-breaker
        try handle.write(contentsOf: Data(event(group: "other", percent: 91, time: fresh).utf8))
        _ = await c.loadTurns(pane)
        report.check("same-timestamp quota update later in the rollout is not dropped as duplicate",
                     store.display(for: pane).rateLimits?.sevenDay?.usedPercentage == 91,
                     "percent=\(String(describing: store.display(for: pane).rateLimits?.sevenDay?.usedPercentage))")

        let acceptedQuota = store.display(for: pane).rateLimits
        let title = "Codex rollout title fixture"
        let titleEvent = #"{"type":"event_msg","payload":{"type":"thread_name_updated","thread_name":"\#(title)"}}"# + "\n"
        let titleReadQuota = event(group: "other", percent: 93, time: fresh.addingTimeInterval(0.5),
                                   resetAt: acceptedQuota?.sevenDay?.resetsAt)
        try handle.write(contentsOf: Data((titleEvent + titleReadQuota).utf8))
        c.scheduleTitleRefresh(pane, delay: 0)
        let titleArrived = await waitFor(2) { pane.titleState.title == title }
        let titlePreservedQuota = store.display(for: pane).rateLimits == acceptedQuota
        _ = await c.loadTurns(pane)
        report.check("a Codex title refresh updates the title and leaves quota to the turn reader",
                     acceptedQuota?.sevenDay?.usedPercentage == 91 && titleArrived && titlePreservedQuota
                         && store.display(for: pane).rateLimits?.sevenDay?.usedPercentage == 93,
                     "title=\(titleArrived) quotaPreserved=\(titlePreservedQuota)")

        // F3: Discarded pre-rebind read that already sees post-rebind file stamp must not block queued reload
        let gate = DispatchSemaphore(value: 0)
        let postClear = fresh.addingTimeInterval(2)
        do {
            c.transcripts.queue.async { gate.wait() }
            defer { gate.signal() }
            try handle.write(contentsOf: Data(event(group: "other", percent: 92, time: fresh.addingTimeInterval(1)).utf8))
            c.refreshTurns(pane)
            c.clearStatus(pane)
            pane.hudCodexQuotaSince = postClear.addingTimeInterval(-0.5)
            try handle.write(contentsOf: Data(event(group: "post-clear", percent: 63, time: postClear).utf8))
            c.refreshTurns(pane)
        }
        let postClearArrived = await waitFor(2) {
            store.display(for: pane).rateLimits?.sevenDay?.usedPercentage == 63
        }
        report.check("a discarded pre-rebind read does not mark the file loaded and block post-rebind quota",
                     postClearArrived,
                     "percent=\(String(describing: store.display(for: pane).rateLimits?.sevenDay?.usedPercentage))")

        try handle.write(contentsOf: Data(event(group: "post-clear", percent: 88, time: postClear.addingTimeInterval(2)).utf8))
        _ = await c.loadTurns(pane)
        let sawRemovedReport = store.display(for: pane).rateLimits?.sevenDay?.usedPercentage == 88
        let rewritten = meta + event(group: "post-clear", percent: 63, time: postClear)
            + event(group: "third", percent: 54, time: postClear.addingTimeInterval(1))
        try Data(rewritten.utf8).write(to: file, options: .atomic)
        _ = await c.loadTurns(pane)
        report.check("a rewritten rollout clears quota when the remaining groups are ambiguous",
                     sawRemovedReport && store.display(for: pane).rateLimits == nil)

        guard let closingPane = c.newTab(pane) else {
            report.check("Codex close fixture pane is available", false)
            return
        }
        let previousWorkspace = c.model.selected
        c.select(workspace)
        defer { if let previousWorkspace { c.select(previousWorkspace) } }
        let closingFile = FileManager.default.temporaryDirectory.appendingPathComponent("rollout-close-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: closingFile) }
        let closingSession = "rollout-hud-close"
        closingPane.agentKind = .codex
        closingPane.claudeSessionID = closingSession
        closingPane.transcriptPath = closingFile.path
        let closeReportAt = Date().addingTimeInterval(1)
        let closeResetAt = closeReportAt.addingTimeInterval(3_600)
        let closeMeta = #"{"type":"session_meta","payload":{"id":"\#(closingSession)"}}"# + "\n"
        let closeQuota = event(group: "close", percent: 77, time: closeReportAt, resetAt: closeResetAt)
        try Data((closeMeta + closeQuota).utf8).write(to: closingFile)
        c.scheduleTelemetryRefresh(closingPane, delay: 0)
        let quotaBeforeClose = await waitFor(2) { store.display(for: closingPane).rateLimits?.sevenDay?.usedPercentage == 77 }

        let closingHandle = try FileHandle(forWritingTo: closingFile)
        defer { try? closingHandle.close() }
        try closingHandle.seekToEnd()
        let queuedQuota = event(group: "close", percent: 74, time: closeReportAt.addingTimeInterval(1), resetAt: closeResetAt)
        try closingHandle.write(contentsOf: Data(queuedQuota.utf8))
        let readsBeforeClose = await c.transcripts.readAttempts()
        let closedDuringRead: Bool
        let clearedOnClose: Bool
        do {
            let releaseRead = DispatchSemaphore(value: 0)
            c.transcripts.queue.async { releaseRead.wait() }
            defer { releaseRead.signal() }
            c.scheduleTelemetryRefresh(closingPane, delay: 0)
            let readStarted = await waitFor(2) { closingPane.hover.loading }
            c.closePane(closingPane)
            closedDuringRead = readStarted && closingPane.hover.loading && c.pane(id: closingPane.id) == nil
            clearedOnClose = store.display(for: closingPane).rateLimits == nil
        }
        let closeReadFinished = await waitFor(2) { !closingPane.hover.loading }
        let readsAfterClose = await c.transcripts.readAttempts()
        let quotaStillCleared = store.display(for: closingPane).rateLimits == nil
        report.check("a scheduled Codex rollout read completing after pane close cannot restore quota",
                     quotaBeforeClose && closedDuringRead && clearedOnClose && closeReadFinished
                         && readsAfterClose[1] > readsBeforeClose[1] && quotaStillCleared,
                     "before=\(quotaBeforeClose) closedDuringRead=\(closedDuringRead) finished=\(closeReadFinished) "
                         + "reads=\(readsBeforeClose[1])->\(readsAfterClose[1]) cleared=\(clearedOnClose)/\(quotaStillCleared)")
    } catch {
        report.check("Codex rollout fixture succeeded", false, String(describing: error))
    }
}

@MainActor
func checkTurnTimingContinuity(_ report: Report, controller c: LmuxController) async {
    guard let store = c.model.telemetryStore else { return }

    // F1: Codex OSC turn start preserved across shared-server session bind and late UserPromptSubmit
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hud-codex-turn-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    do {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fakeCodex = dir.appendingPathComponent("codex")
        // Not /bin/sh: on macOS it execs the real shell a moment later, and for that moment the process
        // has no argv, so foregroundIsCodex is false and the report sent then is ignored.
        try "#!/bin/bash\nwhile :; do sleep 1; done\n".write(to: fakeCodex, atomically: true, encoding: .utf8)
        chmod(fakeCodex.path, 0o755)
        let launch = dir.appendingPathComponent("launch.sh")
        try "#!/bin/bash\nset -m\n'\(fakeCodex.path)'\n".write(to: launch, atomically: true, encoding: .utf8)
        chmod(launch.path, 0o755)

        let codexWS = c.newWorkspace(select: false, program: launch.path)
        defer { c.closeWorkspace(codexWS) }
        guard let codexPane = codexWS.focusedPane else {
            report.check("Codex timing fixture pane available", false)
            return
        }
        let codexReady = await waitFor(5) { c.foregroundIsCodex(codexPane) }
        let rollout = dir.appendingPathComponent("rollout-early-quota.jsonl")
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func writeQuota(_ percent: Int, session: String, at time: Date, to rollout: URL) throws {
            let timestamp = iso.string(from: time)
            let resetsAt = Int(time.timeIntervalSince1970 + 3_600)
            let lines = """
                {"type":"session_meta","payload":{"id":"\(session)"}}
                {"timestamp":"\(timestamp)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":\(percent),"resets_at":\(resetsAt),"window_minutes":10080}}}}

                """
            try Data(lines.utf8).write(to: rollout)
        }
        let oscStart = Date()
        c.programStatus(codexPane, .init(state: .working, app: "codex", at: oscStart))
        let oscRecorded = codexPane.hudActivityStartedAt == oscStart && codexPane.hudActivityEndedAt == nil

        var startHook = try HookEvent(paneID: codexPane.id, payload: [
            "hook_event_name": "SessionStart", "source": "startup", "session_id": "codex-shared-turn",
            "transcript_path": rollout.path
        ])
        startHook.agent = .codex
        c.routeSharedCodex(startHook)
        let stillPending = codexPane.claudeSessionID == nil
        try writeQuota(27, session: "codex-shared-turn", at: oscStart.addingTimeInterval(0.05), to: rollout)
        let bound = await waitFor(3) { codexPane.claudeSessionID == "codex-shared-turn" }
        let quotaArrived = await waitFor(2) {
            store.display(for: codexPane).rateLimits?.sevenDay?.usedPercentage == 27
        }
        report.check("shared Codex binding picks up the quota written before the session was matched",
                     stillPending && bound && quotaArrived)
        let preservedAfterBind = bound
            && codexPane.hudActivityStartedAt == oscStart
            && codexPane.hudActivityEndedAt == nil

        var promptHook = try HookEvent(paneID: codexPane.id, payload: [
            "hook_event_name": "UserPromptSubmit", "session_id": "codex-shared-turn", "prompt": "hi"
        ])
        promptHook.agent = .codex
        c.routeSharedCodex(promptHook)
        let preservedAfterPrompt = codexPane.hudActivityStartedAt == oscStart
            && codexPane.hudActivityEndedAt == nil
        report.check("shared Codex hook binding and late UserPromptSubmit preserve OSC turn start",
                     codexReady && oscRecorded && preservedAfterBind && preservedAfterPrompt,
                     "ready=\(codexReady) osc=\(oscRecorded) bind=\(preservedAfterBind) prompt=\(preservedAfterPrompt)")

        let directSession = "codex-direct-replacement"
        let directRollout = dir.appendingPathComponent("rollout-direct-replacement.jsonl")
        let directStart = Date().addingTimeInterval(-0.2)
        c.programStatus(codexPane, .init(state: .idle, app: "codex", at: directStart.addingTimeInterval(-0.05)))
        c.programStatus(codexPane, .init(state: .working, app: "codex", at: directStart))
        let directActivity = codexPane.openHUDActivityID
        try writeQuota(42, session: directSession, at: directStart.addingTimeInterval(0.05), to: directRollout)
        var directReplacement = try HookEvent(paneID: codexPane.id, payload: [
            "hook_event_name": "SessionStart", "source": "startup", "session_id": directSession,
            "transcript_path": directRollout.path
        ])
        directReplacement.agent = .codex
        directReplacement.claudePGID = codexPane.foregroundPID
        c.handleHook(directReplacement)
        let directQuotaArrived = await waitFor(2) {
            store.display(for: codexPane).rateLimits?.sevenDay?.usedPercentage == 42
        }
        report.check("a foreground Codex replacement keeps quota written before its SessionStart callback",
                     codexReady && bound && directQuotaArrived && codexPane.claudeSessionID == directSession
                         && directActivity != nil && codexPane.openHUDActivityID == directActivity,
                     "ready=\(codexReady) fromBound=\(bound) switched=\(codexPane.claudeSessionID == directSession) "
                         + "sameTurn=\(directActivity != nil && codexPane.openHUDActivityID == directActivity) quota=\(directQuotaArrived)")
        c.programStatus(codexPane, .init(state: .clear, app: "codex"))

        // F1: Shared Codex turn cancelled while binder is waiting must not restart HUD timing when queued hooks arrive
        let cancelWS = c.newWorkspace(select: false, program: launch.path)
        defer { c.closeWorkspace(cancelWS) }
        if let cancelPane = cancelWS.focusedPane {
            let cancelReady = await waitFor(5) { c.foregroundIsCodex(cancelPane) }
            let cancelStart = Date()
            let cancelEnd = cancelStart.addingTimeInterval(0.2)
            var queuedStart = try HookEvent(paneID: cancelPane.id, payload: [
                "hook_event_name": "SessionStart", "source": "startup", "session_id": "codex-cancelled-bind"
            ])
            queuedStart.agent = .codex
            var queuedPrompt = try HookEvent(paneID: cancelPane.id, payload: [
                "hook_event_name": "UserPromptSubmit", "session_id": "codex-cancelled-bind", "prompt": "cancel me"
            ])
            queuedPrompt.agent = .codex
            queuedPrompt.sentAtNanos = UInt64(cancelStart.timeIntervalSince1970 * 1_000_000_000)
            c.routeSharedCodex(queuedStart)
            c.routeSharedCodex(queuedPrompt)
            c.programStatus(cancelPane, .init(state: .working, app: "codex", at: cancelStart))
            c.programStatus(cancelPane, .init(state: .idle, app: "codex", at: cancelEnd))
            let boundAfterCancel = await waitFor(3) { cancelPane.claudeSessionID == "codex-cancelled-bind" }
            let stayedStopped = cancelPane.hudActivityStartedAt == cancelStart
                && cancelPane.hudActivityEndedAt == cancelEnd
                && !store.display(for: cancelPane).isTimingActivity
            report.check("shared Codex turn cancelled during bind wait stays stopped after queued hooks",
                         cancelReady && boundAfterCancel && stayedStopped,
                         "ready=\(cancelReady) bound=\(boundAfterCancel) start=\(String(describing: cancelPane.hudActivityStartedAt)) end=\(String(describing: cancelPane.hudActivityEndedAt)) timing=\(store.display(for: cancelPane).isTimingActivity) "
                             + c.actionLog.filter { $0.contains(cancelPane.id.prefix(8)) }.suffix(6).joined(separator: " | "))
            c.clearStatus(cancelPane)
            var lateTool = try HookEvent(paneID: cancelPane.id, payload: [
                "hook_event_name": "PostToolUse", "session_id": "codex-cancelled-bind", "tool_name": "Bash"
            ])
            lateTool.agent = .codex
            c.routeSharedCodex(lateTool)
            c.routeSharedCodex(queuedPrompt)
            let stayedClear = store.display(for: cancelPane).activityElapsed(at: Date()) == nil
            let nextStart = Date()
            c.programStatus(cancelPane, .init(state: .working, app: "codex", at: nextStart))
            report.check("cleared Codex turns stay gone through late hooks and the next OSC turn starts",
                         stayedStopped && stayedClear && cancelPane.hudActivityStartedAt == nextStart
                             && store.display(for: cancelPane).isTimingActivity,
                         "clear=\(stayedClear) next=\(cancelPane.hudActivityStartedAt == nextStart)")
            let replacementActivity = cancelPane.openHUDActivityID
            var replacement = try HookEvent(paneID: cancelPane.id, payload: [
                "hook_event_name": "SessionStart", "source": "startup", "session_id": "codex-replacement-bind"
            ])
            replacement.agent = .codex
            replacement.receivedAtNanos = clock_gettime_nsec_np(CLOCK_REALTIME)
            // Deliver the matching hook after the correlation window to simulate queued handling.
            await sleepMs(Int(LmuxController.codexBindWindow * 1_000) + 100)
            c.routeSharedCodex(replacement)
            let replacementBound = await waitFor(3) { cancelPane.claudeSessionID == "codex-replacement-bind" }
            let sameActivity = replacementActivity != nil && cancelPane.openHUDActivityID == replacementActivity
            let sameStart = cancelPane.hudActivityStartedAt == nextStart
            let bindingLog = c.actionLog.filter { $0.contains("codex-replacement-bind") }.joined(separator: " | ")
            report.check("a verified Codex replacement session takes over the matching OSC turn",
                         replacementBound && sameActivity && sameStart,
                         "bound=\(replacementBound) session=\(cancelPane.claudeSessionID ?? "none") "
                             + "sameActivity=\(sameActivity) sameStart=\(sameStart) "
                             + "foreground=\(c.foregroundIsCodex(cancelPane)) pending=\(c.codexBinder.pending["codex-replacement-bind"] != nil) \(bindingLog)")
        } else {
            report.check("Codex cancelled-bind fixture pane available", false)
        }

        let clearWS = c.newWorkspace(select: false, program: launch.path)
        defer { c.closeWorkspace(clearWS) }
        if let clearPane = clearWS.focusedPane {
            let ready = await waitFor(5) { c.foregroundIsCodex(clearPane) }
            let session = "codex-pending-before-clear"
            func sharedHook(_ name: String, tool: String? = nil, sentAt: Date? = nil) throws {
                var payload = ["hook_event_name": name, "session_id": session]
                payload["tool_name"] = tool
                var hook = try HookEvent(paneID: clearPane.id, payload: payload)
                hook.agent = .codex
                hook.sentAtNanos = sentAt.map { UInt64($0.timeIntervalSince1970 * 1_000_000_000) }
                c.routeSharedCodex(hook)
            }
            c.programStatus(clearPane, .init(state: .working, app: "codex"))
            try sharedHook("SessionStart")
            let pending = clearPane.claudeSessionID == nil
            let oldToolAt = Date()
            c.clearStatus(clearPane)
            let newStart = Date()
            c.programStatus(clearPane, .init(state: .working, app: "codex", at: newStart))
            try sharedHook("PreToolUse", tool: "Bash", sentAt: oldToolAt)
            try sharedHook("UserPromptSubmit")
            try sharedHook("PreToolUse", tool: "Read")
            let rebound = await waitFor(3) { clearPane.claudeSessionID == session }
            report.check("a pending Codex session binds from its first prompt after clear without replaying the stale batch",
                         ready && pending && rebound && clearPane.hudActivityStartedAt == newStart
                             && clearPane.lastTool == "Read")
        } else {
            report.check("Codex clear-before-bind fixture pane available", false)
        }

        // OSC-only Codex (no hook session bound) exiting via clear stops HUD timing cleanly
        let oscOnlyWS = c.newWorkspace(select: false, program: launch.path)
        defer { c.closeWorkspace(oscOnlyWS) }
        if let oscPane = oscOnlyWS.focusedPane {
            let oscOnlyReady = await waitFor(5) { c.foregroundIsCodex(oscPane) }
            c.programStatus(oscPane, .init(state: .working, app: "codex", at: oscStart))
            let startedTiming = oscPane.hudActivityStartedAt == oscStart && store.display(for: oscPane).isTimingActivity
            c.programStatus(oscPane, .init(state: .clear, app: "codex"))
            let clearedTiming = oscPane.hudActivityStartedAt == nil
                && oscPane.hudActivityEndedAt == nil
                && !store.display(for: oscPane).isTimingActivity
            report.check("OSC-only Codex exit clears HUD activity timing on the idle shell",
                         oscOnlyReady && startedTiming && clearedTiming,
                         "ready=\(oscOnlyReady) started=\(startedTiming) cleared=\(clearedTiming)")
        } else {
            report.check("OSC-only Codex fixture pane available", false)
        }
    } catch {
        report.check("Codex turn timing fixture succeeded", false, String(describing: error))
    }

    // F2: Replying to permission request keeps same turn timing; actual completion/interruption freezes it
    let ws = c.newWorkspace(select: false)
    defer { c.closeWorkspace(ws) }
    guard let pane = ws.focusedPane else { return }
    func sendHook(_ payload: [String: Any], sentAt: Date? = nil) {
        var event = try! HookEvent(paneID: pane.id, payload: payload)
        event.claudePGID = pane.foregroundPID
        event.sentAtNanos = sentAt.map { UInt64($0.timeIntervalSince1970 * 1_000_000_000) }
        c.handleHook(event)
    }
    sendHook(["hook_event_name": "SessionStart", "source": "startup", "session_id": "perm-timing"])
    sendHook(["hook_event_name": "UserPromptSubmit", "session_id": "perm-timing", "prompt": "run"])
    let turnStart = pane.hudActivityStartedAt
    sendHook(["hook_event_name": "PermissionRequest", "session_id": "perm-timing", "tool_name": "Bash"])
    let asked = pane.needsInput && pane.hudActivityEndedAt == nil
    c.userTyped(pane)
    let afterReplyNotEnded = pane.agent.state == .idle && pane.hudActivityEndedAt == nil
    let idleDisplay = store.display(for: pane)
    let idleNow = (turnStart ?? Date()).addingTimeInterval(10)
    let idleFooter = WindowFooterView.presentation(telemetry: idleDisplay, git: nil, now: idleNow)
    let idleHost = NSHostingView(rootView: InspectorTraceView(display: idleDisplay, now: idleNow))
    idleHost.frame = NSRect(x: 0, y: 0, width: 320, height: 600)
    idleHost.layoutSubtreeIfNeeded()
    let idleTraceSynced = await waitFor(1) { traceTexts(in: idleHost).contains("0:10") }
    report.check("Footer and Trace agree on elapsed time during transient idle after permission reply",
                 idleFooter.elapsedText == "0:10" && idleTraceSynced,
                 "footer=\(idleFooter.elapsedText ?? "nil") trace=\(traceTexts(in: idleHost).prefix(8))")
    sendHook(["hook_event_name": "PreToolUse", "session_id": "perm-timing", "tool_name": "Bash", "tool_use_id": "t-1"])
    let resumedDisplay = store.display(for: pane)
    let resumedFooter = turnStart.map {
        WindowFooterView.presentation(telemetry: resumedDisplay, git: nil, now: $0.addingTimeInterval(25))
    }
    let continuedTiming = pane.agent.state == .running
        && resumedDisplay.activityStartedAt == turnStart
        && resumedDisplay.activityEndedAt == nil
        && resumedFooter?.elapsedText == "0:25"
    report.check("answering a permission prompt continues timing the same turn",
                 turnStart != nil && asked && afterReplyNotEnded && continuedTiming,
                 "asked=\(asked) afterReply=\(afterReplyNotEnded) continued=\(continuedTiming) footer=\(resumedFooter?.elapsedText ?? "nil")")

    sendHook(["hook_event_name": "Interrupt", "session_id": "perm-timing"])
    let endedOnInterrupt = pane.agent.state == .idle && pane.hudActivityEndedAt != nil
    sendHook(["hook_event_name": "UserPromptSubmit", "session_id": "perm-timing", "prompt": "next"])
    let restarted = pane.hudActivityStartedAt != nil && pane.hudActivityEndedAt == nil
    sendHook(["hook_event_name": "Stop", "session_id": "perm-timing", "last_assistant_message": "done"])
    let endedOnStop = pane.agent.state == .done && pane.hudActivityEndedAt != nil
    report.check("actual turn interruption and completion record HUD activity end time",
                 endedOnInterrupt && restarted && endedOnStop)

    let hookOnly = c.newWorkspace(select: false)
    defer { c.closeWorkspace(hookOnly) }
    if let codex = hookOnly.focusedPane {
        let start = Date().addingTimeInterval(-10)
        func sendCodex(_ name: String, offset: TimeInterval, child: String? = nil) {
            var payload = ["hook_event_name": name, "session_id": "hook-only-interrupt"]
            payload["agent_id"] = child
            var event = try! HookEvent(paneID: codex.id, payload: payload)
            event.agent = .codex
            event.claudePGID = codex.foregroundPID
            event.sentAtNanos = UInt64(start.addingTimeInterval(offset).timeIntervalSince1970 * 1_000_000_000)
            c.handleHook(event)
        }
        sendCodex("SessionStart", offset: 0)
        sendCodex("UserPromptSubmit", offset: 2)
        sendCodex("SubagentStart", offset: 3, child: "current-child")
        let activity = codex.openHUDActivityID
        sendCodex("Interrupt", offset: 1)
        let retained = activity != nil && codex.openHUDActivityID == activity
            && codex.agent.state == .running && codex.agent.runningSubagentCountForHUD == 1
        sendCodex("Interrupt", offset: 4)
        report.check("a delayed interrupt preserves the newer Codex turn and its child",
                     retained && codex.agent.state == .idle && codex.hudActivityEndedAt != nil
                         && codex.agent.runningSubagentCountForHUD == 0)
    } else {
        report.check("Codex hook-only interrupt fixture pane available", false)
    }

    sendHook(["hook_event_name": "UserPromptSubmit", "session_id": "perm-timing", "prompt": "background"])
    sendHook(["hook_event_name": "Stop", "session_id": "perm-timing",
              "background_tasks": [["type": "subagent", "id": "hud-child", "status": "running"]]])
    let waitedForChild = pane.agent.awaitingBackgroundSubagents && pane.openHUDActivityID != nil
    sendHook(["hook_event_name": "Notification", "session_id": "perm-timing", "notification_type": "idle_prompt"])
    report.check("idle prompt closes the HUD turn after background subagents finish",
                 waitedForChild && pane.agent.state == .done && pane.hudActivityEndedAt != nil)

    // F12: Pressing Escape during a Claude permission prompt stops HUD timing via the keyboard path
    let claudeProj = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/projects/hud-perm-cancel-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: claudeProj) }
    do {
        try FileManager.default.createDirectory(at: claudeProj, withIntermediateDirectories: true)
        let cancelSessionID = UUID().uuidString.lowercased()
        let transcript = claudeProj.resolvingSymlinksInPath().appendingPathComponent("\(cancelSessionID).jsonl")
        let common = #""isSidechain":false,"userType":"external","cwd":"/tmp","sessionId":"\#(cancelSessionID)","version":"2.1.280""#
        let lines = """
        {"parentUuid":null,\(common),"type":"user","message":{"role":"user","content":"run tool"},"uuid":"u1","timestamp":"2026-11-02T10:00:00.000Z","promptSource":"typed"}
        {"parentUuid":"u1",\(common),"type":"assistant","message":{"id":"msg_1","role":"assistant","content":[{"type":"text","text":"running"}]},"uuid":"a1","timestamp":"2026-11-02T10:00:01.000Z"}
        """
        try lines.write(to: transcript, atomically: true, encoding: .utf8)
        sendHook(["hook_event_name": "SessionStart", "source": "startup", "session_id": cancelSessionID, "transcript_path": transcript.path])
        sendHook(["hook_event_name": "UserPromptSubmit", "session_id": cancelSessionID, "prompt": "run tool", "transcript_path": transcript.path])
        sendHook(["hook_event_name": "SubagentStart", "session_id": cancelSessionID, "agent_id": "cancel-child"])
        sendHook(["hook_event_name": "PreToolUse", "session_id": cancelSessionID, "tool_name": "Bash", "tool_use_id": "cancel-tool"])
        sendHook(["hook_event_name": "PreToolUse", "session_id": cancelSessionID, "agent_id": "cancel-child",
                  "tool_name": "Read", "tool_use_id": "cancel-child-tool"])
        sendHook(["hook_event_name": "PermissionRequest", "session_id": cancelSessionID, "tool_name": "Bash", "transcript_path": transcript.path])
        let waitingPerm = pane.needsInput && pane.hudActivityStartedAt != nil && pane.hudActivityEndedAt == nil
        let startBeforeArrow = pane.hudActivityStartedAt
        if let arrow = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.function],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
            characters: "\u{F701}", charactersIgnoringModifiers: "\u{F701}", isARepeat: false, keyCode: 125
        ) {
            pane.surface?.keyDown(with: arrow)
        }
        let waitingTools = Set(["cancel-tool", "cancel-child-tool"])
        let runningTools = Set(pane.agent.toolStream.entries.filter { $0.status == .running }.compactMap(\.toolUseID))
        let timingWhileIdle = pane.agent.state == .idle && store.display(for: pane).isTimingActivity
        let workWhileIdle = runningTools == waitingTools && pane.agent.runningSubagentCountForHUD == 1
        if let escEvent = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
            characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 0x35
        ) {
            pane.surface?.keyDown(with: escEvent)
        }
        let marker = """
        {"parentUuid":"a1",\(common),"type":"user","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]},"uuid":"x1","timestamp":"2026-11-02T10:00:02.000Z"}

        """
        let handle = try FileHandle(forWritingTo: transcript)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(("\n" + marker).utf8))
        let stoppedAfterEsc = await waitFor(2.0) {
            pane.hudActivityEndedAt != nil && !store.display(for: pane).isTimingActivity
        }
        report.check("Escape after a permission dialog arrow stops the same HUD turn",
                     waitingPerm && timingWhileIdle && stoppedAfterEsc && pane.hudActivityStartedAt == startBeforeArrow,
                     "waiting=\(waitingPerm) idle=\(timingWhileIdle) ended=\(pane.hudActivityEndedAt != nil)")
        let interruptedTools = Set(pane.agent.toolStream.entries.filter { $0.status == .interrupted }.compactMap(\.toolUseID))
        let cancelledChild = pane.agent.subagentActivities.first { $0.id == "cancel-child" }
        report.check("Escape after a permission dialog arrow finalizes the same HUD turn's tools and child",
                     workWhileIdle && stoppedAfterEsc && interruptedTools == waitingTools
                         && pane.agent.activeSubagents.isEmpty && pane.agent.runningSubagentCountForHUD == 0
                         && cancelledChild?.isRunning == false,
                     "activeBeforeEscape=\(workWhileIdle) interrupted=\(interruptedTools) childRunning=\(String(describing: cancelledChild?.isRunning))")

        let sentBeforeInterrupt = pane.hudActivityEndedAt?.addingTimeInterval(-0.01)
        sendHook(["hook_event_name": "SubagentStart", "session_id": cancelSessionID, "agent_id": "interrupted-late-child"],
                 sentAt: sentBeforeInterrupt)
        sendHook(["hook_event_name": "PreToolUse", "session_id": cancelSessionID, "tool_name": "Bash",
                  "tool_use_id": "interrupted-late-tool"], sentAt: sentBeforeInterrupt)
        report.check("confirmed interruption rejects in-flight child and tool starts",
                     sentBeforeInterrupt != nil && pane.agent.state == .idle && pane.agent.runningSubagentCountForHUD == 0
                        && !pane.agent.toolStream.entries.contains { $0.toolUseID == "interrupted-late-tool" })

        sendHook(["hook_event_name": "UserPromptSubmit", "session_id": cancelSessionID, "prompt": "new turn"])
        sendHook(["hook_event_name": "PermissionRequest", "session_id": cancelSessionID, "tool_name": "Bash"])
        c.userTyped(pane)
        let nextActivity = pane.openHUDActivityID
        if let ctrlC = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.control],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
            characters: "\u{03}", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8
        ) {
            pane.surface?.keyDown(with: ctrlC)
        }
        let checked = c.interruptChecks[pane.id] != nil
        let finishedCheck = await waitFor(2.0) { c.interruptChecks[pane.id] == nil }
        report.check("Ctrl+C cannot apply an old transcript interruption to the new HUD turn",
                     checked && finishedCheck && nextActivity != nil && pane.openHUDActivityID == nextActivity
                         && store.display(for: pane).isTimingActivity)

        c.interruptKeyPressed(pane, esc: false)
        let pendingCheck = c.interruptChecks[pane.id] != nil
        sendHook(["hook_event_name": "UserPromptSubmit", "session_id": cancelSessionID, "prompt": "replace the pending turn"])
        sendHook(["hook_event_name": "SubagentStart", "session_id": cancelSessionID, "agent_id": "replacement-child"])
        sendHook(["hook_event_name": "PreToolUse", "session_id": cancelSessionID, "tool_name": "Read", "tool_use_id": "replacement-tool"])
        let replacement = pane.openHUDActivityID
        let markerAfterReplacement = marker.replacingOccurrences(of: "\"uuid\":\"x1\"", with: "\"uuid\":\"x2\"")
        try handle.write(contentsOf: Data(("\n" + markerAfterReplacement + "\n").utf8))
        await sleepMs(400)
        report.check("a new prompt invalidates the previous turn's pending interrupt check",
                     pendingCheck && replacement != nil && replacement != nextActivity
                         && c.interruptChecks[pane.id] == nil && pane.openHUDActivityID == replacement
                         && pane.agent.toolStream.entries.first { $0.toolUseID == "replacement-tool" }?.status == .running
                         && pane.agent.subagentActivities.first { $0.id == "replacement-child" }?.isRunning == true)
    } catch {
        report.check("F12 permission cancel fixture succeeded", false, String(describing: error))
    }
}
