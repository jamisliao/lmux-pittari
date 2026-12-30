import AppKit
import Foundation
import LmuxSessions

extension LmuxController {
    public var askStore: AskSessionStore { model.askStore }

    private static let askWaitUnauthorizedError = "unknown or unauthorized ask session"
    private static let crossPaneAskOff = "asking another pane from inside lmux is off (defaults write dev.lmux.app allowCrossPaneSend -bool true)"

    /// Synchronously validates tenant permissions and creates a pending `AskSession`.
    public func handleAskCreate(_ req: [String: Any]) -> [String: Any] {
        let namedPane = req["pane"] as? String

        let caller = resolveCaller(req)
        if case .invalidToken = caller { return Self.refused(Self.invalidPaneToken) }
        var tokenPane: Pane?
        if case .pane(let p) = caller { tokenPane = p }
        let pidPane = tokenPane == nil ? caller.tab : nil

        let targetPane: Pane?
        let createdInsidePane: Bool

        if let tokenPane {
            createdInsidePane = true
            if let namedPane, !namedPane.isEmpty {
                guard let named = pane(id: namedPane) else {
                    return ["ok": false, "error": "no such pane: \(namedPane)"]
                }
                if named !== tokenPane && !allowCrossPaneSend {
                    return ["ok": false, "error": Self.crossPaneAskOff]
                }
                targetPane = named
            } else {
                targetPane = tokenPane
            }
        } else {
            // Unauthenticated caller (no valid LMUX_PANE_NONCE token).
            if let pidPane, let namedPane, !namedPane.isEmpty, namedPane != pidPane.id {
                return ["ok": false, "error": "cannot target another pane without a pane token"]
            }
            guard allowExternalSend else {
                return ["ok": false, "error": Self.externalSendOff]
            }
            if !allowCrossPaneSend, case .inspector = caller {
                return ["ok": false, "error": Self.crossPaneAskOff]
            }
            if let namedPane, !namedPane.isEmpty {
                guard let named = pane(id: namedPane) else {
                    return ["ok": false, "error": "no such pane: \(namedPane)"]
                }
                targetPane = named
            } else if let pidPane {
                targetPane = pidPane
            } else {
                targetPane = model.selected?.focusedPane
            }
            createdInsidePane = false
        }

        guard let target = targetPane else {
            return ["ok": false, "error": "no target pane available"]
        }
        guard target.surface != nil else {
            return ["ok": false, "error": "not a terminal: \(target.id)"]
        }

        guard let specObj = req["spec"] as? [String: Any] else {
            return ["ok": false, "error": "ask-create requires spec object"]
        }
        let lenient = req["lenient"] as? Bool ?? false
        let spec: AskSpec
        do {
            spec = try AskSpec.parse(jsonObject: specObj, lenient: lenient)
        } catch {
            return ["ok": false, "error": "\(error)"]
        }

        let wasFocused = isPaneFocused(target)
        let sessionID = Self.randomToken()
        let source = AskContextBuilder.captureSource(for: target)
        let session: AskSession
        do {
            session = try askStore.create(
                spec: spec,
                paneID: target.id,
                createdInsidePane: createdInsidePane,
                sessionID: sessionID,
                source: source
            )
        } catch {
            return ["ok": false, "error": "\(error)"]
        }

        session.capturedToolEntries = Array(target.agent.toolStream.entries.suffix(5))
        refreshAskWorkspaceDigest(for: session)
        populateLegacyAskContext(session)
        populateAskReferences(session, cwd: source.cwd)
        syncAskStates()
        recordAskNotification(for: session, target: target, wasFocused: wasFocused)

        return [
            "ok": true,
            "sessionId": session.id,
            "pane": target.id,
            "queued": askStore.pendingCount(for: target.id)
        ]
    }

    func syncAskStates() {
        let focusedPane = model.selected?.focusedPane
        let focusedBefore = focusedPane?.hasPendingAsk ?? false
        for pane in model.workspaces.flatMap(\.panes) {
            if let active = askStore.activeSession(for: pane.id) {
                let title = active.spec.title.trimmingCharacters(in: .whitespacesAndNewlines)
                pane.pendingAskTitle = title.isEmpty ? nil : title
                if !pane.hasPendingAsk { pane.hasPendingAsk = true }
            } else {
                pane.pendingAskTitle = nil
                if pane.hasPendingAsk { pane.hasPendingAsk = false }
            }
        }
        refreshPaneChrome()
        scheduleWaitCheck()
        let focusedAfter = focusedPane?.hasPendingAsk ?? false
        if focusedBefore != focusedAfter || (!focusedAfter && (model.inspectorTab == .ask || model.inspectorAutoOpenedByAsk)) {
            syncInspectorForFocusedPane()
        }
    }

    /// Synchronizes dynamic `.ask` tab visibility, auto-open/collapse restore, and inspector draft focus.
    public func syncInspectorForFocusedPane() {
        let focusedPane = model.selected?.focusedPane
        let hasAsk = focusedPane.flatMap { askStore.activeSession(for: $0.id) } != nil

        if model.inspectorTab != .ask {
            model.lastNonAskInspectorTab = model.inspectorTab
        }

        if hasAsk {
            // Keep the current terminal as the keyboard recipient until the user selects Ask.
            if focusedInspectorTerminal != nil {
                root?.needsLayout = true
                return
            }
            if !model.inspectorVisible {
                model.inspectorVisible = true
                model.inspectorAutoOpenedByAsk = true
            }
            if model.inspectorTab != .ask {
                let wasPreview = model.inspectorTab == .preview
                pendingInspectorTerminalFocus = nil
                model.inspectorTab = .ask
                updateInspectorTerminalVisibility()
                if wasPreview { focusCurrent() }
            }
        } else {
            if model.inspectorTab == .ask {
                model.inspectorTab = model.lastNonAskInspectorTab
                clearInspectorTextFocusIfNeeded()
            }
            if model.inspectorAutoOpenedByAsk {
                model.inspectorVisible = false
                model.inspectorAutoOpenedByAsk = false
                clearInspectorTextFocusIfNeeded()
            }
            if model.inspectorVisible && model.inspectorTab == .documents {
                refreshSessionDocuments(for: model.hudPane)
            }
        }
        root?.needsLayout = true
    }

    func clearInspectorTextFocusIfNeeded() {
        guard let window,
              let host = root?.rightInspectorHost,
              let fr = window.firstResponder as? NSView,
              fr is NSText,
              fr.isDescendant(of: host) else {
            return
        }
        focusCurrent()
    }

    private func recordAskNotification(for session: AskSession, target: Pane, wasFocused: Bool) {
        let titleText = session.spec.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let summaryTitle = titleText.isEmpty ? "待確認問題" : titleText
        target.lastAlertAt = Date()
        if !wasFocused {
            target.unread += 1
            noteAttentionNeeded(target)
            notifier.post(
                title: target.workspace?.title ?? "lmux",
                body: summaryTitle,
                paneID: target.id,
                kind: "needsInput"
            )
        }
        model.recordNotification(NotificationEntry(
            paneID: target.id,
            workspaceID: target.workspace?.id,
            title: target.workspace?.title ?? "lmux",
            message: summaryTitle,
            kind: "needsInput",
            read: wasFocused
        ))
        refreshPaneChrome()
    }

    private func authorizeAskSessionAccess(sessionID: String?, token: String?) -> String? {
        guard let sessionID, !sessionID.isEmpty else { return nil }
        // Only a token names a tab here (no peer pid): a caller without one is outside.
        let caller = resolveCaller(token: token, peerPID: nil)
        if case .invalidToken = caller { return nil }

        let meta: (paneID: String, createdInsidePane: Bool)?
        if let active = askStore.session(id: sessionID) {
            meta = (active.paneID, active.createdInsidePane)
        } else {
            meta = askStore.cachedOutcomeMeta(sessionID: sessionID)
        }
        guard let meta else { return nil }

        let callerTokenPane = caller.tab
        if meta.createdInsidePane {
            // External callers can NEVER access a pane-originated session, even with allowExternalSend or allowCrossPaneSend.
            guard let callerTokenPane else { return nil }
            if callerTokenPane.id != meta.paneID && !allowCrossPaneSend { return nil }
        } else {
            guard allowExternalSend else { return nil }
        }
        return sessionID
    }

    /// Attaches a long-lived `ask-wait` responder after strict tenant authorization checks.
    public func startAskWait(
        _ req: [String: Any],
        reply: @escaping ([String: Any]) -> Void
    ) -> () -> Void {
        guard let sessionID = authorizeAskSessionAccess(
            sessionID: req["sessionId"] as? String,
            token: req["token"] as? String
        ) else {
            reply(["ok": false, "error": Self.askWaitUnauthorizedError])
            return {}
        }

        let requireAck = (req["ack"] as? Bool) == true
        let cancel = askStore.attachWaiter(sessionID: sessionID, requireAck: requireAck) { outcome in
            reply(Self.formatAskWaitOutcome(outcome, sessionID: sessionID))
        }
        return cancel ?? {}
    }

    /// Acknowledges receipt of a terminal Ask outcome so the bounded cache entry can be retired.
    public func handleAskAck(_ req: [String: Any]) -> [String: Any] {
        guard let sessionID = authorizeAskSessionAccess(
            sessionID: req["sessionId"] as? String,
            token: req["token"] as? String
        ) else {
            return ["ok": false, "error": Self.askWaitUnauthorizedError]
        }
        askStore.acknowledgeOutcome(sessionID: sessionID)
        return ["ok": true]
    }

    func refreshAskWorkspaceDigests(cwds: Set<String>? = nil) {
        for session in askStore.pendingContextSessions(cwds: cwds) {
            refreshAskWorkspaceDigest(for: session)
        }
    }

    func invalidateAskContexts(_ invalidations: [DigestInvalidation]) {
        for session in askStore.invalidateContexts(invalidations) {
            populateLegacyAskContext(session)
        }
    }

    func refreshAskWorkspaceDigest(for session: AskSession) {
        session.digestContextGeneration = UUID()
        let generation = session.digestContextGeneration
        if askContextLoader.publishWarmDigest(for: session, in: askStore) { return }
        guard let cwd = session.contextSource?.cwd else { return }

        Task { @MainActor [weak self, weak session] in
            guard let self, let session else { return }
            let snapshot = await self.askContextLoader.loadSnapshot(cwd)
            self.askStore.publishWorkspaceDigest(
                snapshot, availability: self.askContextLoader.availability(), for: session, generation: generation
            )
        }
    }

    func populateLegacyAskContext(_ session: AskSession) {
        guard let source = session.contextSource else { return }
        let generation = session.legacyContextGeneration
        let gitSnapshot = model.gitDiffService.snapshot
        let toolEntries = session.capturedToolEntries
        session.isLoadingContext = true
        Task { @MainActor [weak self, weak session] in
            guard let self, let session,
                  self.askStore.session(id: session.id) === session,
                  session.legacyContextGeneration == generation else { return }
            let prepared = await AskContextBuilder.prepare(
                for: source,
                toolEntries: toolEntries,
                transcripts: self.transcripts,
                activeGitSnapshot: gitSnapshot,
                transcriptAccess: self.askContextLoader.transcriptAccess
            )
            guard self.askStore.session(id: session.id) === session,
                  session.legacyContextGeneration == generation else { return }
            self.askStore.publishLegacyContext(prepared.validatedContext(), for: session, generation: generation)
            session.isLoadingContext = false
        }
    }

    private func populateAskReferences(_ session: AskSession, cwd: String?) {
        guard session.spec.questions.contains(where: { !$0.refs.isEmpty || !$0.gitDiff.isEmpty }) else { return }

        Task { @MainActor [weak self, weak session] in
            guard let self, let session, self.askStore.session(id: session.id) === session else { return }
            var repoRoot: String?
            let hasFileRefs = session.spec.questions.contains { !$0.refs.isEmpty }
            if hasFileRefs, let cwd, !cwd.isEmpty {
                let top = await GitDiffService.runGitHardened(["rev-parse", "--show-toplevel"], cwd: cwd)
                let lines = top.stdout.split(separator: "\n", omittingEmptySubsequences: true)
                if top.status == 0, lines.count == 1 {
                    repoRoot = GitDiffService.validatedCheckoutRoot(reported: String(lines[0]), cwd: cwd)
                }
            }
            let refDirectory = AskRefLoader.fileRefDirectory(baseDir: cwd, repoRoot: repoRoot)

            let allDiffPaths = Array(Set(session.spec.questions.flatMap(\.gitDiff)))
            var diffResultsByPath: [String: AskGitDiffRefResult] = [:]
            if !allDiffPaths.isEmpty {
                let loadedDiffs = await AskRefLoader.loadGitDiffs(allDiffPaths, cwd: cwd)
                for item in loadedDiffs {
                    diffResultsByPath[item.id] = item
                }
            }

            for q in session.spec.questions {
                guard self.askStore.session(id: session.id) === session else { return }
                if !q.refs.isEmpty {
                    let loadedRefs = await Task.detached(priority: .utility) {
                        q.refs.map { AskRefLoader.loadFileRef($0, directory: refDirectory) }
                    }.value
                    guard self.askStore.session(id: session.id) === session else { return }
                    session.loadedFileRefs[q.id] = loadedRefs
                }
                if !q.gitDiff.isEmpty {
                    session.loadedGitDiffs[q.id] = q.gitDiff.compactMap { diffResultsByPath[$0] }
                }
            }
        }
    }

    private static func formatAskWaitOutcome(_ outcome: AskWaitOutcome, sessionID: String) -> [String: Any] {
        switch outcome.status {
        case "submitted":
            return [
                "ok": true,
                "status": "submitted",
                "sessionId": sessionID,
                "answers": outcome.answers.map { $0.toJSONObject() }
            ]
        case "cancelled":
            return [
                "ok": true,
                "status": "cancelled",
                "sessionId": sessionID,
                "note": outcome.note ?? "User cancelled ask session"
            ]
        case "lost":
            return [
                "ok": true,
                "status": "lost",
                "sessionId": sessionID,
                "note": outcome.note ?? "Session lost"
            ]
        case "superseded":
            return [
                "ok": false,
                "status": "superseded",
                "error": outcome.note ?? "Waiter superseded"
            ]
        default:
            return ["ok": false, "error": askWaitUnauthorizedError]
        }
    }
}
