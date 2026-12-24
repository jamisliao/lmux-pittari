import Foundation
import LmuxTerminal

/// A control request with a parameter that makes no sense.
struct ControlRequestError: Error { let message: String }

/// How much of a terminal `lmux read` and `lmux inspector read` return.
enum TerminalRead: Equatable {
    case lines(Int), viewport, all

    static let defaultLines = 100
    static let maxLines = 10_000
    static let maxBytes = 1 << 20

    init(_ req: [String: Any]) throws(ControlRequestError) {
        let mode = req["mode"] ?? "lines"
        switch mode as? String {
        case "viewport", "all":
            guard req["lines"] == nil else { throw ControlRequestError(message: "lines goes only with mode lines") }
            self = mode as? String == "all" ? .all : .viewport
        case "lines":
            guard let raw = req["lines"] else { self = .lines(Self.defaultLines); return }
            guard let n = Self.wholeNumber(raw) else { throw ControlRequestError(message: "lines must be a whole number") }
            self = .lines(max(1, min(n, Self.maxLines)))
        default:
            throw ControlRequestError(message: "unknown read mode: \(mode)")
        }
    }

    /// JSON's `true` is an NSNumber too, and would read as 1.
    private static func wholeNumber(_ value: Any) -> Int? {
        if let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
        return value as? Int
    }
}

extension LmuxController {
    /// A terminal's plain text within the read limits, on screen or hidden. A surface that was never
    /// drawn has no scrollbar yet: its row count comes from libghostty, and `screenText` copies the
    /// whole scrollback before the cut here.
    static func boundedText(_ surface: SurfaceView, _ read: TerminalRead) -> String {
        let text: String
        switch read {
        case .viewport:
            text = surface.readText(viewportOnly: true)
        case .all:
            text = tailLines(surface.screenText(rows: TerminalRead.maxLines), count: TerminalRead.maxLines)
        case .lines(let n):
            let rows = Int(surface.surfaceSize?.rows ?? 0)
            text = tailLines(surface.screenText(rows: n + max(rows, 100)), count: n)
        }
        return tailUTF8(text, maxBytes: TerminalRead.maxBytes)
    }

    /// The last `count` lines, without the blank rows under them. Scans from the end: the cost is
    /// what's returned, not the scrollback.
    static func tailLines(_ text: String, count: Int) -> String {
        guard count > 0 else { return "" }
        let utf8 = text.utf8, newline = UInt8(ascii: "\n")
        var end = utf8.endIndex
        while true {
            let start = utf8[..<end].lastIndex(of: newline).map { utf8.index(after: $0) } ?? utf8.startIndex
            if !text[start..<end].allSatisfy(\.isWhitespace) { break }
            guard start > utf8.startIndex else { return "" }
            end = utf8.index(before: start)
        }
        var start = utf8.startIndex, cursor = end
        for _ in 0..<count {
            guard let nl = utf8[..<cursor].lastIndex(of: newline) else { start = utf8.startIndex; break }
            start = utf8.index(after: nl)
            cursor = nl
        }
        return String(text[start..<end])
    }

    static func tailUTF8(_ text: String, maxBytes: Int) -> String {
        guard maxBytes > 0 else { return "" }
        let utf8 = text.utf8
        guard utf8.count > maxBytes else { return text }
        var start = utf8.index(utf8.endIndex, offsetBy: -maxBytes)
        if let newline = utf8[start...].firstIndex(of: UInt8(ascii: "\n")),
           utf8.index(after: newline) < utf8.endIndex {
            start = utf8.index(after: newline)
        } else {
            while start < utf8.endIndex, (utf8[start] & 0xC0) == 0x80 {
                start = utf8.index(after: start)
            }
        }
        return String(decoding: utf8[start...], as: UTF8.self)
    }

    /// `lmux read`: a tab's text for the tab itself, the tab that opened it, any tab's token with
    /// `allowCrossPaneSend`, or (`allowExternalSend`) a caller outside lmux that names it.
    func handlePaneRead(_ req: [String: Any]) -> [String: Any] {
        let caller = resolveCaller(req), id = Self.paneID(in: req) ?? caller.tab?.id
        var denial = accessDenial(caller, to: id ?? "")
        // Narrower than `send`: even with allowCrossPaneSend, a process without its tab's token reads only
        // that tab, and the Inspector terminal none.
        switch caller {
        case .inspector: denial = denial ?? .crossPaneDenied
        case .tokenlessPane(let me) where me.id != id: denial = denial ?? .crossPaneDenied
        default: break
        }
        switch denial {
        case nil: break
        case .crossPaneDenied?:
            return Self.refused("only this tab and the worker tabs it opened can be read from here "
                + "(a worker tab stops being yours when either of you moves to another workspace)")
        case .externalDenied?: return Self.refused(Self.externalOff("reading tabs of"))
        case let other?: return Self.refused(denialMessage(other, pane: id ?? ""))
        }
        guard let id else { return Self.refused("read needs a pane id (--pane ID; lmux list shows them)") }
        let read: TerminalRead
        do { read = try TerminalRead(req) } catch { return Self.refused(error.message) }
        guard let target = pane(id: id) else { return Self.refused(denialMessage(.noSuchPane, pane: id)) }
        guard let surface = target.surface, surface.surface != nil else { return Self.refused(denialMessage(.notTerminal, pane: id)) }
        if surface.asksForPassword || secureKeyboardEntry { return Self.refused(denialMessage(.secureInput, pane: id)) }
        return ["ok": true, "pane": target.id, "workspace": target.workspace?.id ?? "", "title": target.headerTitle,
                "state": target.display.stateName, "agent": target.agentName ?? "", "session": target.claudeSessionID ?? "",
                "running": runningProcess(target) ?? "", "text": Self.boundedText(surface, read)]
    }
}
