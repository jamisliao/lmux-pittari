import AppKit
import LmuxTerminal

extension LmuxController {
    private static let inspectorSecureInputError =
        "inspector terminal is in secure password input mode"
    private static let inspectorNotOpenError =
        "inspector terminal is not open in this workspace"
    private static let inspectorSelfCallerError =
        "inspector terminal cannot control itself via lmux inspector"
    private static let defaultInspectorReadLines = 100
    private static let maxInspectorReadLines = 10_000
    private static let maxInspectorReadBytes = 1 << 20

    private enum InspectorWorkspaceResolution {
        case ok(Workspace)
        case error(String)
    }

    private func resolveInspectorWorkspace(for req: [String: Any]) -> InspectorWorkspaceResolution {
        let token = req["token"] as? String
        if let token, !token.isEmpty, pane(token: token) == nil {
            return .error("invalid pane token")
        }
        if let tokenPane = pane(token: token) {
            guard let workspace = tokenPane.workspace else {
                return .error("calling pane has no workspace")
            }
            if let requested = req["workspace"] as? String, !requested.isEmpty, requested != workspace.id {
                return .error("cross-workspace inspector access is denied")
            }
            return .ok(workspace)
        }
        let peerPID = req["_peerpid"] as? Int
        if isInspectorPeer(peerPID) {
            return .error(Self.inspectorSelfCallerError)
        }
        if let caller = callerPane(token: nil, peerPID: peerPID) {
            guard allowExternalSend else {
                return .error(Self.externalSendOff)
            }
            guard let workspace = caller.workspace else {
                return .error("calling pane has no workspace")
            }
            if let requested = req["workspace"] as? String, !requested.isEmpty, requested != workspace.id {
                return .error("cross-workspace inspector access is denied")
            }
            return .ok(workspace)
        }
        guard allowExternalSend else {
            return .error(Self.externalSendOff)
        }
        if let requested = req["workspace"] as? String, !requested.isEmpty {
            guard let ws = model.workspaces.first(where: { $0.id == requested }) else {
                return .error("no such workspace: \(requested)")
            }
            return .ok(ws)
        }
        guard let selected = model.selected else {
            return .error("no workspace is open")
        }
        return .ok(selected)
    }

    private func ensureInspectorTerminalForControl(in workspace: Workspace, reveal: Bool) -> SurfaceView? {
        let launchedNew = workspace.inspectorTerminal == nil
        if launchedNew {
            openInspectorTerminal(in: workspace, focus: false)
        }
        guard let terminal = workspace.inspectorTerminal else { return nil }
        if reveal, workspace === model.selected {
            let needsReveal = !model.inspectorVisible || model.inspectorTab != .terminal
            if needsReveal || launchedNew || terminal.window !== window {
                let previousResponder = window?.firstResponder
                let wasInsideInspector: Bool = {
                    guard let view = previousResponder as? NSView, let host = root?.rightInspectorHost else { return false }
                    return view.isDescendant(of: host)
                }()
                if needsReveal {
                    showInspectorTab(.terminal)
                    pendingInspectorTerminalFocus = nil
                } else {
                    root?.needsLayout = true
                }
                root?.layoutSubtreeIfNeeded()
                if !wasInsideInspector, let previousResponder,
                   (previousResponder as? NSView)?.window === window || !(previousResponder is NSView),
                   window?.firstResponder !== previousResponder {
                    window?.makeFirstResponder(previousResponder)
                }
            }
        }
        updateInspectorTerminalVisibility()
        return terminal
    }

    func handleInspectorStatus(_ req: [String: Any]) -> [String: Any] {
        switch resolveInspectorWorkspace(for: req) {
        case .error(let msg):
            return ["ok": false, "error": msg]
        case .ok(let workspace):
            let terminal = workspace.inspectorTerminal
            let open = terminal != nil
            let visible = open && terminal === visibleInspectorTerminal
            let running = terminal.flatMap { inspectorTerminalRunningProcess($0) } ?? ""
            let foregroundPID = Int(terminal?.foregroundPID ?? 0)
            let passwordInput = (terminal?.passwordInput == true) || secureKeyboardEntry
            return [
                "ok": true,
                "workspace": workspace.id,
                "open": open,
                "visible": visible,
                "running": running,
                "foregroundPid": foregroundPID,
                "passwordInput": passwordInput
            ]
        }
    }

    func handleInspectorOpen(_ req: [String: Any]) -> [String: Any] {
        switch resolveInspectorWorkspace(for: req) {
        case .error(let msg):
            return ["ok": false, "error": msg]
        case .ok(let workspace):
            let background = req["background"] as? Bool == true
            guard let terminal = ensureInspectorTerminalForControl(in: workspace, reveal: !background) else {
                return ["ok": false, "error": "failed to launch inspector terminal"]
            }
            return [
                "ok": true,
                "workspace": workspace.id,
                "open": true,
                "visible": terminal === visibleInspectorTerminal
            ]
        }
    }

    private struct PreparedInspectorRead: Sendable {
        let workspaceID: String
        let snapshot: String
        let requestedRange: Range<String.Index>
        let running: String
        let visible: Bool
        let raw: Bool
        let deadline: ContinuousClock.Instant
    }

    private enum InspectorReadPrep {
        case ok(PreparedInspectorRead)
        case error(String)
    }

    private func prepareInspectorRead(_ req: [String: Any], buffer: String? = nil) -> InspectorReadPrep {
        let deadline = ContinuousClock.now.advanced(by: inspectorRedactor.budgets.totalDeadline)
        switch resolveInspectorWorkspace(for: req) {
        case .error(let msg):
            return .error(msg)
        case .ok(let workspace):
            guard let terminal = workspace.inspectorTerminal, terminal.surface != nil else {
                return .error(Self.inspectorNotOpenError)
            }
            if terminal.passwordInput || secureKeyboardEntry {
                return .error(Self.inspectorSecureInputError)
            }
            let mode = req["mode"] as? String ?? "lines"
            let snapshot: String
            let requestedRange: Range<String.Index>
            switch mode {
            case "viewport":
                snapshot = Self.boundedInspectorSnapshot(buffer ?? terminal.readText(viewportOnly: true),
                                                         maxLines: Self.maxInspectorReadLines)
                requestedRange = snapshot.startIndex..<snapshot.endIndex
            case "all":
                snapshot = Self.boundedInspectorSnapshot(buffer ?? terminal.screenText(rows: Self.maxInspectorReadLines),
                                                         maxLines: Self.maxInspectorReadLines)
                requestedRange = snapshot.startIndex..<snapshot.endIndex
            default:
                let requested = req["lines"] as? Int ?? Self.defaultInspectorReadLines
                let clamped = max(1, min(requested, Self.maxInspectorReadLines))
                let viewportRows = Int(terminal.scrollbar?.len ?? 0)
                let fetchRows = min(Self.maxInspectorReadLines, clamped + max(viewportRows, 100))
                snapshot = Self.boundedInspectorSnapshot(buffer ?? terminal.screenText(rows: fetchRows), maxLines: fetchRows)
                requestedRange = Self.tailLinesRange(in: snapshot, count: clamped)
            }
            let running = inspectorTerminalRunningProcess(terminal) ?? ""
            let raw = Self.isStrictJSONTrue(req["raw"])
            return .ok(PreparedInspectorRead(
                workspaceID: workspace.id,
                snapshot: snapshot,
                requestedRange: requestedRange,
                running: running,
                visible: terminal === visibleInspectorTerminal,
                raw: raw,
                deadline: deadline
            ))
        }
    }

    private static func isStrictJSONTrue(_ value: Any?) -> Bool {
        guard let value else { return false }
        if let number = value as? NSNumber {
            return CFGetTypeID(number) == CFBooleanGetTypeID() && number.boolValue
        }
        return (value as? Bool) == true
    }

    private static func inspectorReadResponse(_ prepared: PreparedInspectorRead,
                                              result: InspectorRedactionResult) -> [String: Any] {
        [
            "ok": true,
            "workspace": prepared.workspaceID,
            "text": result.text,
            "running": prepared.running,
            "visible": prepared.visible,
            "redaction": result.metadata.dictionary
        ]
    }

    private static func rawResult(for prepared: PreparedInspectorRead) -> InspectorRedactionResult {
        InspectorRedactionResult(
            text: String(prepared.snapshot[prepared.requestedRange]),
            metadata: InspectorRedactionMetadata(mode: .raw, fallbackReason: nil, layer1Hits: 0, layer2Hits: 0)
        )
    }

    func handleInspectorRead(_ req: [String: Any]) -> [String: Any] {
        switch prepareInspectorRead(req) {
        case .error(let msg):
            return ["ok": false, "error": msg]
        case .ok(let prepared):
            if prepared.raw {
                return Self.inspectorReadResponse(prepared, result: Self.rawResult(for: prepared))
            }
            switch inspectorRedactor.redactLayer1OnlyBounded(prepared.snapshot,
                                                             requestedRange: prepared.requestedRange,
                                                             fallbackReason: .unavailable,
                                                             deadline: prepared.deadline) {
            case .success(let result):
                return Self.inspectorReadResponse(prepared, result: result)
            case .failure:
                return ["ok": false, "error": InspectorOutputRedactor.layer1BudgetErrorMessage]
            }
        }
    }

    func handleInspectorReadAsync(_ req: [String: Any], buffer: String? = nil) async -> [String: Any] {
        switch prepareInspectorRead(req, buffer: buffer) {
        case .error(let msg):
            return ["ok": false, "error": msg]
        case .ok(let prepared):
            if prepared.raw {
                return Self.inspectorReadResponse(prepared, result: Self.rawResult(for: prepared))
            }
            let redactor = inspectorRedactor
            switch await redactor.redactBounded(prepared.snapshot,
                                                requestedRange: prepared.requestedRange,
                                                deadline: prepared.deadline) {
            case .success(let result):
                return Self.inspectorReadResponse(prepared, result: result)
            case .failure:
                return ["ok": false, "error": InspectorOutputRedactor.layer1BudgetErrorMessage]
            }
        }
    }

    func startInspectorRead(_ req: [String: Any], reply: @escaping ([String: Any]) -> Void) -> () -> Void {
        switch prepareInspectorRead(req) {
        case .error(let msg):
            reply(["ok": false, "error": msg])
            return {}
        case .ok(let prepared):
            if prepared.raw {
                reply(Self.inspectorReadResponse(prepared, result: Self.rawResult(for: prepared)))
                return {}
            }
            let redactor = inspectorRedactor
            let task = Task {
                let bounded = await redactor.redactBounded(prepared.snapshot,
                                                           requestedRange: prepared.requestedRange,
                                                           deadline: prepared.deadline)
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    switch bounded {
                    case .success(let result):
                        reply(Self.inspectorReadResponse(prepared, result: result))
                    case .failure:
                        reply(["ok": false, "error": InspectorOutputRedactor.layer1BudgetErrorMessage])
                    }
                }
            }
            return { task.cancel() }
        }
    }

    private static func tailLinesRange(in text: String, count: Int) -> Range<String.Index> {
        guard count > 0, !text.isEmpty else { return text.startIndex..<text.startIndex }
        let utf8 = text.utf8
        var lines: [Range<String.Index>] = []
        var lineStart = utf8.startIndex
        var idx = utf8.startIndex
        while idx < utf8.endIndex {
            if utf8[idx] == UInt8(ascii: "\n") {
                lines.append(lineStart..<idx)
                idx = utf8.index(after: idx)
                lineStart = idx
            } else {
                idx = utf8.index(after: idx)
            }
        }
        lines.append(lineStart..<utf8.endIndex)
        while let last = lines.last, text[last].trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }
        guard !lines.isEmpty else { return text.startIndex..<text.startIndex }
        let startLine = max(0, lines.count - count)
        return lines[startLine].lowerBound..<lines[lines.count - 1].upperBound
    }

    static func boundedInspectorSnapshot(_ text: String, maxLines: Int) -> String {
        guard maxLines > 0 else { return "" }
        let snapshot = tailUTF8(text, maxBytes: maxInspectorReadBytes)
        let bytes = snapshot.utf8
        // A final LF terminates the last row, including when it follows CR.
        var remaining = maxLines
        for index in bytes.indices.dropLast().reversed() where bytes[index] == UInt8(ascii: "\n") {
            remaining -= 1
            if remaining == 0 {
                return String(snapshot[bytes.index(after: index)...])
            }
        }
        return snapshot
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

    func handleInspectorSend(_ req: [String: Any]) -> [String: Any] {
        guard let text = req["text"] as? String else {
            return ["ok": false, "error": "inspector-send needs text"]
        }
        switch resolveInspectorWorkspace(for: req) {
        case .error(let msg):
            return ["ok": false, "error": msg]
        case .ok(let workspace):
            if secureKeyboardEntry {
                return ["ok": false, "error": Self.inspectorSecureInputError]
            }
            let allowOpen = req["open"] as? Bool ?? true
            let background = req["background"] as? Bool == true
            let terminal: SurfaceView
            if let existing = workspace.inspectorTerminal, existing.surface != nil {
                if existing.passwordInput {
                    return ["ok": false, "error": Self.inspectorSecureInputError]
                }
                if existing.inputHeld {
                    return ["ok": false, "error": "inspector terminal is busy"]
                }
                if !background, workspace === model.selected,
                   !model.inspectorVisible || model.inspectorTab != .terminal || existing.window !== window {
                    _ = ensureInspectorTerminalForControl(in: workspace, reveal: true)
                }
                terminal = existing
            } else {
                guard allowOpen else {
                    return ["ok": false, "error": Self.inspectorNotOpenError]
                }
                guard let launched = ensureInspectorTerminalForControl(in: workspace, reveal: !background),
                      launched.surface != nil else {
                    return ["ok": false, "error": "failed to launch inspector terminal"]
                }
                terminal = launched
            }
            if terminal.passwordInput || secureKeyboardEntry {
                return ["ok": false, "error": Self.inspectorSecureInputError]
            }
            if terminal.inputHeld {
                return ["ok": false, "error": "inspector terminal is busy"]
            }
            terminal.sendText(text)
            return [
                "ok": true,
                "workspace": workspace.id,
                "open": true,
                "visible": terminal === visibleInspectorTerminal
            ]
        }
    }
}
