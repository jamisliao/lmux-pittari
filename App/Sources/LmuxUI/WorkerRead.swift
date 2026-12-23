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
}
