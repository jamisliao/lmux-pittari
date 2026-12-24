import Foundation
import LmuxTerminal

// Worker tabs (beat: worker-tab.feature, ADR-0007): a tab opened by another tab's `lmux new-tab`
// can be read, typed into and closed by that tab. One level deep, one direction, in memory only.

/// Who sent a control request.
enum ControlCaller {
    /// It carries a token no open pane has: refused (except by `notify`), never treated as a caller
    /// from outside.
    case invalidToken
    /// A process holding this tab's token. Only this one can own Worker tabs.
    case pane(Pane)
    /// A process on this tab's tty without its token (it cleared its environment).
    case tokenlessPane(Pane)
    case inspector
    /// Outside lmux. A process that also leaves the tty (`setsid`) looks like this too: these rules
    /// guard against mistakes, they aren't a sandbox (see `callerPane`).
    case external

    /// The tab it runs in, with or without the token.
    var tab: Pane? {
        switch self {
        case .pane(let p), .tokenlessPane(let p): return p
        case .invalidToken, .inspector, .external: return nil
        }
    }
}

extension LmuxController {
    static let invalidPaneToken = "invalid pane token"
    static let workerContained = "this is a worker tab: it can't open tabs or workspaces, or use the Inspector terminal "
        + "(ask the tab that opened it)"

    static func refused(_ message: String) -> [String: Any] { ["ok": false, "error": message] }

    /// The pane a request names; an empty id is none.
    static func paneID(in req: [String: Any]) -> String? {
        (req["pane"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    func resolveCaller(_ req: [String: Any]) -> ControlCaller {
        if let raw = req["token"], !(raw is String) { return .invalidToken }
        return resolveCaller(token: req["token"] as? String, peerPID: req["_peerpid"] as? Int)
    }

    func resolveCaller(token: String?, peerPID: Int?) -> ControlCaller {
        if let token, !token.isEmpty {
            return pane(token: token).map(ControlCaller.pane) ?? .invalidToken
        }
        if isInspectorPeer(peerPID) { return .inspector }
        return callerPane(token: nil, peerPID: peerPID).map(ControlCaller.tokenlessPane) ?? .external
    }

    /// Why `caller` may not read or type into the tab `targetID`, nil if it may. The answer is the
    /// same for a tab that doesn't exist: an unauthorized caller learns nothing about it.
    func accessDenial(_ caller: ControlCaller, to targetID: String, allowExternal: Bool, allowCrossPane: Bool) -> SendResult? {
        switch caller {
        case .invalidToken:
            return .invalidToken
        case .pane(let me):
            let owns = pane(id: targetID)?.spawnedByPaneID == me.id
            return me.id == targetID || owns || allowCrossPane ? nil : .crossPaneDenied
        case .tokenlessPane(let me):
            guard allowExternal else { return .externalDenied }
            return me.id == targetID || allowCrossPane ? nil : .crossPaneDenied
        case .inspector:
            guard allowExternal else { return .externalDenied }
            return allowCrossPane ? nil : .crossPaneDenied
        case .external:
            return allowExternal ? nil : .externalDenied
        }
    }

    func accessDenial(_ caller: ControlCaller, to targetID: String) -> SendResult? {
        accessDenial(caller, to: targetID, allowExternal: allowExternalSend, allowCrossPane: allowCrossPaneSend)
    }

    /// A Worker tab stays in its own tab: no tabs, workspaces or Inspector terminal from there.
    func containmentDenial(_ caller: ControlCaller) -> String? {
        guard !allowCrossPaneSend, caller.tab?.isWorker == true else { return nil }
        return Self.workerContained
    }

    /// Live Worker tabs one tab may have. Each is a shell: an agent in a loop must not fill the machine.
    static let maxWorkers = 16
    static let maxWorkerTitle = 128

    /// `--title` as one line of text: whitespace (line breaks included) becomes single spaces, other
    /// control characters go, at most 128 characters stay (`Pane.titleCap` is what gets shown). nil when
    /// nothing is left to show.
    static func cleanWorkerTitle(_ raw: String) -> String? {
        var kept = String.UnicodeScalarView()
        for u in raw.unicodeScalars {
            if u == "\n" || u == "\r" || u == "\t" {
                kept.append(" ")
            } else if u.value >= 0x20, !(0x7F...0x9F).contains(u.value) {
                kept.append(u)
            }
        }
        let line = String(kept).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let title = String(line.prefix(maxWorkerTitle)).trimmingCharacters(in: .whitespaces)
        return Pane.displayTitle(title).isEmpty ? nil : title
    }

    /// `lmux new-tab`: a tab in the named pane, else beside the calling tab, else in the focused pane.
    /// Opened by a tab in its own workspace, it is that tab's Worker tab.
    func handleNewTab(_ req: [String: Any]) -> [String: Any] {
        let caller = resolveCaller(req), named = Self.paneID(in: req), command = req["command"] as? String
        if case .invalidToken = caller { return Self.refused(Self.invalidPaneToken) }
        if let denial = containmentDenial(caller) { return Self.refused(denial) }
        if case .tokenlessPane(let me) = caller, let named, named != me.id {
            return Self.refused("opening a tab in another pane needs this pane's token")
        }
        var owner: Pane?
        if case .pane(let me) = caller {
            owner = me
        } else if command != nil, !allowExternalSend {
            return Self.refused(Self.externalSendOff)
        }

        let target: Pane?
        if let named { target = pane(id: named) } else { target = caller.tab ?? model.selected?.focusedPane }
        guard let target else { return Self.refused("no such pane: \(named ?? "")") }

        var cwd: String?
        if let raw = req["cwd"] {
            let path = ((raw as? String ?? "") as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
                return Self.refused("no such directory: \(path)")
            }
            cwd = path
        }
        var title: String?
        if let raw = req["title"] {
            title = Self.cleanWorkerTitle(raw as? String ?? "")
            guard title != nil else { return Self.refused("the title has no visible text") }
        }
        // A Worker tab let out by allowCrossPaneSend still owns nothing: one level only.
        if let me = owner, me.isWorker || target.workspace !== me.workspace { owner = nil }
        if let me = owner, let ws = me.workspace, ws.panes.filter({ $0.spawnedByPaneID == me.id }).count >= Self.maxWorkers {
            return Self.refused("this tab already has \(Self.maxWorkers) worker tabs; close one first (lmux close ID)")
        }
        guard let tab = newTab(target, after: target, cwd: cwd, title: title, spawnedBy: owner, command: command,
                               select: req["background"] as? Bool != true) else {
            return Self.refused("no such pane: \(target.id)")
        }
        var answer: [String: Any] = ["ok": true, "workspace": tab.workspace?.id ?? "", "pane": tab.id,
                                     "title": tab.headerTitle, "cwd": tab.cwd ?? ""]
        if let by = tab.spawnedByPaneID { answer["spawnedBy"] = by }
        return answer
    }

    /// `parent` closes or leaves the workspace: its Worker tabs become ordinary tabs.
    func releaseWorkers(of parent: Pane) {
        for ws in model.workspaces {
            let workers = ws.panes.filter { $0.spawnedByPaneID == parent.id }
            guard !workers.isEmpty else { continue }
            for p in workers { p.spawnedByPaneID = nil }
            refreshTabStrips(ws)
        }
    }

    /// A tab moved: ownership holds only inside one workspace, and doesn't come back with the tab.
    func clearWorkerOwnershipIfWorkspaceChanged(_ tab: Pane, from old: Workspace?, to new: Workspace) {
        guard old !== new else { return }
        tab.spawnedByPaneID = nil
        releaseWorkers(of: tab)
    }

    /// A refusal as the CLI prints it.
    func denialMessage(_ result: SendResult, pane id: String) -> String {
        switch result {
        case .sent: return ""
        case .noSuchPane: return "no such pane: \(id)"
        case .notTerminal: return "not a terminal: \(id)"
        case .invalidToken: return Self.invalidPaneToken
        case .crossPaneDenied:
            return "sending to another pane from inside lmux is off "
                + "(defaults write dev.lmux.app allowCrossPaneSend -bool true)"
        case .externalDenied: return Self.externalSendOff
        case .paneBusy: return "that pane is busy rewinding Claude Code; try again in a moment"
        case .secureInput:
            return secureKeyboardEntry
                ? "Secure Keyboard Entry is on (lmux menu), so every tab counts as password input"
                : "that pane is in secure password input mode"
        }
    }
}
