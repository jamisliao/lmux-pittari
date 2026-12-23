import Darwin
import LmuxTerminal

// `lmux close`: hard rules nobody can force past, then soft ones that protect work `--force` gives up.
extension LmuxController {
    func handlePaneClose(_ req: [String: Any]) -> [String: Any] {
        let caller = resolveCaller(req), id = Self.paneID(in: req)
        if let denial = closeDenial(caller, of: id) { return Self.refused(denial) }
        guard let id else {
            return Self.refused("close needs a pane id (lmux list shows them); it never closes the tab it runs in")
        }
        guard let target = pane(id: id) else { return Self.refused(denialMessage(.noSuchPane, pane: id)) }
        if caller.tab === target { return Self.refused("a tab can't close itself") }
        guard let surface = target.surface else { return Self.refused(denialMessage(.notTerminal, pane: id)) }
        if target.pinned { return Self.refused("that tab is pinned; the user can unpin it in lmux") }
        if target.busy || surface.inputHeld { return Self.refused(denialMessage(.paneBusy, pane: id)) }
        guard let ws = target.workspace, ws.panes.count > 1 else {
            return Self.refused("that is the last tab of its workspace; the user can close the workspace in lmux")
        }
        if req["force"] as? Bool != true, let reason = closeGuard(target, in: ws) {
            return Self.refused("not closed: \(reason) (--force closes it anyway)")
        }
        // Read before the close: this is the caller's last chance to learn the session to resume.
        let answer: [String: Any] = ["ok": true, "closed": true, "pane": target.id, "workspace": ws.id,
                                     "title": target.headerTitle, "agent": target.agentName ?? "",
                                     "session": target.claudeSessionID ?? "", "state": target.display.stateName]
        closePane(target)
        return answer
    }

    /// Who may close `id` at all. The same answer for a tab that doesn't exist.
    private func closeDenial(_ caller: ControlCaller, of id: String?) -> String? {
        switch caller {
        case .invalidToken:
            return Self.invalidPaneToken
        case .tokenlessPane, .inspector:
            return "closing a tab needs the token of the tab that opened it"
        case .external:
            return allowExternalSend ? nil : Self.externalOff("closing tabs of")
        case .pane(let me):
            // (Its own id goes on to "a tab can't close itself". allowCrossPaneSend is about typing, not this.)
            guard let id, id != me.id, pane(id: id)?.spawnedByPaneID != me.id else { return nil }
            return "only the tab that opened a worker tab can close it"
        }
    }

    /// What closing `p` would lose, nil when nothing would.
    private func closeGuard(_ p: Pane, in ws: Workspace) -> String? {
        // Also in a workspace that isn't selected: the user comes back to the tab they left on screen.
        if ws.root.find(p)?.shownTab === p { return "it is the tab on screen in its pane" }
        switch p.display {
        case .running: return "its agent is still working"
        case .needsInput: return "it is waiting for an answer"
        case .failed: return "its last turn failed, and its output says why"
        case .idle, .done: break
        }
        // (A shell loop has no process of its own: Ghostty knows the shell isn't at its prompt.)
        guard let running = runningProcess(p) ?? (p.surface?.needsConfirmQuit == true ? "a command" : nil) else { return nil }
        if case .done = p.display, foregroundIsItsAgent(p) { return nil }
        return "\(running) is still running in it"
    }

    /// The foreground job is the agent whose state the tab shows. Not idle's business: an agent that
    /// just started is idle too, and so is a tab where something else runs.
    private func foregroundIsItsAgent(_ p: Pane) -> Bool {
        let foreground = p.foregroundPID
        guard foreground > 0 else { return false }
        if p.runsCodex || p.codexReport != nil { return foregroundIsCodex(p) }
        if p.runsClaude, let pid = p.claudePID { return getpgid(pid) == foreground }
        return p.programApp != nil && p.programGroup == foreground
    }
}
