import Foundation
import LmuxTerminal

// Worker tabs (beat: worker-tab.feature, ADR-0007): a tab opened by another tab's `lmux new-tab`
// can be read, typed into and closed by that tab. One level deep, one direction, in memory only.

/// Who sent a control request.
enum ControlCaller {
    /// It carries a token no open pane has: refused, never treated as a caller from outside.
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
}
