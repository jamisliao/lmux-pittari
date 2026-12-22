import Foundation
import LmuxHooks
import LmuxTranscript

public struct SessionCommandSourceKey: Equatable, Sendable {
    public let paneID: String
    public let sessionID: String
    public let transcriptPath: String
    public let generation: UInt64

    public init(paneID: String, sessionID: String, transcriptPath: String, generation: UInt64) {
        self.paneID = paneID
        self.sessionID = sessionID
        self.transcriptPath = transcriptPath
        self.generation = generation
    }
}

public struct SessionCommandItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let handoff: CommandHandoff
    public let source: SessionCommandSourceKey
    public let turnUUID: String
    public let turnIndex: Int
    public let turnGeneration: UInt64
    public let replyVersion: String

    public init(
        id: String,
        handoff: CommandHandoff,
        source: SessionCommandSourceKey,
        turnUUID: String,
        turnIndex: Int,
        turnGeneration: UInt64,
        replyVersion: String
    ) {
        self.id = id
        self.handoff = handoff
        self.source = source
        self.turnUUID = turnUUID
        self.turnIndex = turnIndex
        self.turnGeneration = turnGeneration
        self.replyVersion = replyVersion
    }
}

public struct SessionCommandHandoffState: Equatable, Sendable {
    public var sessionID: String?
    public var transcriptPath: String?
    public var generation: UInt64 = 0
    public var turnGeneration: UInt64 = 0
    public var previousTurnUUID: String?
    public var previousReplyVersion: String?
    public var completedTurnUUID: String?
    public var completedTurnIndex: Int?
    public var completedAtUptime: TimeInterval?
    public var replyVersion: String?
    public var items: [SessionCommandItem] = []

    public init() {}

    public var hasAnyState: Bool {
        sessionID != nil
            || transcriptPath != nil
            || turnGeneration != 0
            || previousTurnUUID != nil
            || previousReplyVersion != nil
            || completedTurnUUID != nil
            || completedTurnIndex != nil
            || completedAtUptime != nil
            || replyVersion != nil
            || !items.isEmpty
    }

    public mutating func noteSessionStart(sessionID: String?, transcriptPath: String?, source: String?) {
        let sameCompactSource = source == "compact"
            && sessionID != nil
            && sessionID == self.sessionID
            && (transcriptPath == nil || transcriptPath == self.transcriptPath)
        if sameCompactSource {
            return
        }
        generation &+= 1
        self.sessionID = sessionID
        self.transcriptPath = transcriptPath
        turnGeneration = 0
        previousTurnUUID = nil
        previousReplyVersion = nil
        completedTurnUUID = nil
        completedTurnIndex = nil
        completedAtUptime = nil
        replyVersion = nil
        items = []
    }

    public mutating func noteTranscriptPath(_ path: String?) {
        guard let path, !path.isEmpty else { return }
        if transcriptPath == nil {
            transcriptPath = path
        } else if transcriptPath != path {
            generation &+= 1
            transcriptPath = path
            turnGeneration = 0
            previousTurnUUID = nil
            previousReplyVersion = nil
            completedTurnUUID = nil
            completedTurnIndex = nil
            completedAtUptime = nil
            replyVersion = nil
            items = []
        }
    }

    public mutating func noteUserPromptSubmit(
        sessionID: String?,
        transcriptPath: String?,
        existingLastTurnUUID: String?,
        existingLastReplyVersion: String? = nil
    ) {
        if let sessionID, !sessionID.isEmpty, self.sessionID == nil {
            self.sessionID = sessionID
            if generation == 0 { generation = 1 }
        }
        if let transcriptPath, !transcriptPath.isEmpty {
            noteTranscriptPath(transcriptPath)
        }
        if let existingLastTurnUUID {
            previousTurnUUID = existingLastTurnUUID
            previousReplyVersion = existingLastReplyVersion
        } else if let completedTurnUUID {
            previousTurnUUID = completedTurnUUID
            previousReplyVersion = replyVersion
        }
        turnGeneration &+= 1
        completedTurnUUID = nil
        completedTurnIndex = nil
        completedAtUptime = nil
        replyVersion = nil
        items = []
    }

    @discardableResult
    public mutating func noteMainStop(sessionID: String?, transcriptPath: String?, at _: TimeInterval = 0) -> Bool {
        if let sessionID, !sessionID.isEmpty {
            if self.sessionID == nil {
                self.sessionID = sessionID
                if generation == 0 { generation = 1 }
            } else if sessionID != self.sessionID {
                return false
            }
        }
        if let transcriptPath, !transcriptPath.isEmpty {
            noteTranscriptPath(transcriptPath)
        }
        return true
    }

    public mutating func invalidate() {
        generation &+= 1
        sessionID = nil
        transcriptPath = nil
        turnGeneration = 0
        previousTurnUUID = nil
        previousReplyVersion = nil
        completedTurnUUID = nil
        completedTurnIndex = nil
        completedAtUptime = nil
        replyVersion = nil
        items = []
    }
}

extension AppModel {
    /// Active Claude terminal tab for the central Command Dock. Never borrows Footer's fallback pane.
    public var commandDockPane: Pane? {
        guard let focused = selected?.focusedPane,
              focused.surface != nil,
              focused.agentKind == .claude,
              focused.runsClaude else {
            return nil
        }
        return focused
    }
}

struct CommandHandoffTracker: Equatable {
    var lastStopAtUptime: TimeInterval?
    var lastStopSessionID: String?
    var expectedStopReply: String?
    var resumedSessionID: String?
    var awaitingTurnReply = false
    var pendingReloadAttempts = 0
}

struct CommandHandoffReadKey: Equatable {
    var generation: UInt64
    var turnGeneration: UInt64
    var turnUUID: String
    var replyVersion: String
}

extension LmuxController {
    private static let commandHandoffMaxReloadAttempts = 15
    private static let commandHandoffReloadDelay: TimeInterval = 0.08

    func clearCommandHandoffTracking(for paneID: String) {
        commandHandoffReloadWork.removeValue(forKey: paneID)?.cancel()
        commandHandoffTrackers.removeValue(forKey: paneID)
        commandHandoffInFlightReads.removeValue(forKey: paneID)
        pendingCommandDraft.removeValue(forKey: paneID)
    }

    func noteCommandHandoffResumed(for pane: Pane, sessionID: String?) {
        guard let sessionID, !sessionID.isEmpty else { return }
        var tracker = commandHandoffTrackers[pane.id] ?? CommandHandoffTracker()
        tracker.resumedSessionID = sessionID
        commandHandoffTrackers[pane.id] = tracker
    }

    func noteCommandHandoffMainStop(
        for pane: Pane,
        sessionID: String?,
        transcriptPath: String?,
        expectedReply: String? = nil,
        at uptime: TimeInterval
    ) {
        let prevGen = pane.commandHandoffs.generation
        guard pane.commandHandoffs.noteMainStop(
            sessionID: sessionID,
            transcriptPath: transcriptPath,
            at: uptime
        ) else {
            return
        }
        if pane.commandHandoffs.generation != prevGen {
            commandHandoffInFlightReads.removeValue(forKey: pane.id)
            pendingCommandDraft.removeValue(forKey: pane.id)
        }
        commandHandoffReloadWork.removeValue(forKey: pane.id)?.cancel()
        let trimmedExpected = expectedReply?.trimmingCharacters(in: .whitespacesAndNewlines)
        commandHandoffTrackers[pane.id] = CommandHandoffTracker(
            lastStopAtUptime: uptime,
            lastStopSessionID: pane.commandHandoffs.sessionID,
            expectedStopReply: (trimmedExpected?.isEmpty == false) ? trimmedExpected : nil,
            awaitingTurnReply: true,
            pendingReloadAttempts: 0
        )
    }

    private func finishAwaitingCommandHandoffReload(for paneID: String) {
        commandHandoffTrackers[paneID]?.awaitingTurnReply = false
        commandHandoffTrackers[paneID]?.pendingReloadAttempts = 0
        commandHandoffReloadWork.removeValue(forKey: paneID)?.cancel()
    }

    private func setCommandHandoffItems(_ items: [SessionCommandItem], on pane: Pane) {
        if pane.commandHandoffs.items != items {
            pane.commandHandoffs.items = items
        }
    }

    static func commandHandoffReplyVersion(for turn: TranscriptIndex.Turn?) -> String? {
        guard let turn, turn.hasReply else { return nil }
        return "\(turn.uuid)|\(turn.assistantUuid ?? "")|\(turn.replySignature)|\(turn.replyHead ?? "")|\(turn.interrupted)"
    }

    func evaluateCommandHandoffsAfterHook(_ pane: Pane) {
        guard pane.agentKind == .claude, pane.runsClaude, let path = pane.transcriptPath else { return }
        if pane.hover.loadedPath == path {
            refreshCommandHandoffs(pane, path: path)
        }
        refreshTurns(pane)
    }

    // A provisional OSC completion can still be followed by a Stop with background work.
    // Check eligibility again after the asynchronous reply read.
    private func canPublishHandoffs(_ pane: Pane, sessionID: String, turnUUID: String) -> Bool {
        guard pane.agent.state == .done, !pane.failed else { return false }
        let tracker = commandHandoffTrackers[pane.id]
        if pane.commandHandoffs.completedTurnUUID == turnUUID { return true }
        if tracker?.awaitingTurnReply == true, tracker?.lastStopSessionID == sessionID { return true }
        return pane.commandHandoffs.turnGeneration == 0
            && (pane.restoredDoneSession == sessionID || tracker?.resumedSessionID == sessionID)
    }

    func refreshCommandHandoffs(_ pane: Pane, path: String) {
        guard pane.agentKind == .claude,
              pane.runsClaude,
              let sessionID = pane.claudeSessionID,
              pane.transcriptPath == path else {
            return
        }

        // If a rewind dropped the previously published turn from the active branch, clear it.
        if let publishedUUID = pane.commandHandoffs.completedTurnUUID,
           !pane.hover.turns.contains(where: { $0.uuid == publishedUUID }) {
            setCommandHandoffItems([], on: pane)
            pane.commandHandoffs.completedTurnUUID = nil
            pane.commandHandoffs.completedTurnIndex = nil
            pane.commandHandoffs.completedAtUptime = nil
            pane.commandHandoffs.replyVersion = nil
        }

        let tracker = commandHandoffTrackers[pane.id]

        guard let lastTurn = pane.hover.turns.last else {
            if tracker?.awaitingTurnReply == true {
                scheduleCommandHandoffReload(pane, path: path)
            }
            return
        }

        if pane.commandHandoffs.turnGeneration > 0,
           let previousUUID = pane.commandHandoffs.previousTurnUUID,
           lastTurn.uuid == previousUUID,
           Self.commandHandoffReplyVersion(for: lastTurn) == pane.commandHandoffs.previousReplyVersion {
            if tracker?.awaitingTurnReply == true {
                scheduleCommandHandoffReload(pane, path: path)
            }
            return
        }

        if lastTurn.interrupted {
            setCommandHandoffItems([], on: pane)
            finishAwaitingCommandHandoffReload(for: pane.id)
            return
        }

        guard lastTurn.hasReply, let replyVersion = Self.commandHandoffReplyVersion(for: lastTurn) else {
            setCommandHandoffItems([], on: pane)
            if tracker?.awaitingTurnReply == true {
                scheduleCommandHandoffReload(pane, path: path)
            }
            return
        }

        guard canPublishHandoffs(pane, sessionID: sessionID, turnUUID: lastTurn.uuid) else { return }

        if let expected = tracker?.expectedStopReply,
           tracker?.awaitingTurnReply == true,
           let head = lastTurn.replyHead?.trimmingCharacters(in: .whitespacesAndNewlines),
           !head.isEmpty {
            let expectedPrefix = String(expected.prefix(min(expected.count, 80)))
            if !head.hasPrefix(expectedPrefix) && !head.contains(expectedPrefix) {
                scheduleCommandHandoffReload(pane, path: path)
                return
            }
        }

        if pane.commandHandoffs.completedTurnUUID == lastTurn.uuid,
           pane.commandHandoffs.replyVersion == replyVersion {
            finishAwaitingCommandHandoffReload(for: pane.id)
            return
        }

        // Reply version changed or first completion for this turn: clear stale items before async read.
        if pane.commandHandoffs.completedTurnUUID == lastTurn.uuid,
           pane.commandHandoffs.replyVersion != replyVersion {
            setCommandHandoffItems([], on: pane)
        }

        let readKey = CommandHandoffReadKey(
            generation: pane.commandHandoffs.generation,
            turnGeneration: pane.commandHandoffs.turnGeneration,
            turnUUID: lastTurn.uuid,
            replyVersion: replyVersion
        )
        if commandHandoffInFlightReads[pane.id] == readKey {
            return
        }
        commandHandoffInFlightReads[pane.id] = readKey

        let capturedSource = SessionCommandSourceKey(
            paneID: pane.id,
            sessionID: sessionID,
            transcriptPath: path,
            generation: pane.commandHandoffs.generation
        )
        let capturedTurnGen = pane.commandHandoffs.turnGeneration
        let capturedTurnUUID = lastTurn.uuid
        let capturedTurnIndex = lastTurn.index
        let capturedReplyVersion = replyVersion
        let paneID = pane.id

        Task { [weak self, weak pane] in
            guard let self, let pane else { return }
            defer {
                if self.commandHandoffInFlightReads[paneID] == readKey {
                    self.commandHandoffInFlightReads.removeValue(forKey: paneID)
                }
            }

            let markdown: String?
            if let customLoader = self.commandHandoffReplyLoaderForTests {
                markdown = await customLoader(pane, lastTurn)
            } else {
                markdown = await self.replyText(pane, lastTurn)
            }

            guard self.pane(id: pane.id) === pane,
                  pane.agentKind == .claude,
                  pane.runsClaude,
                  pane.claudeSessionID == capturedSource.sessionID,
                  pane.transcriptPath == capturedSource.transcriptPath,
                  pane.commandHandoffs.generation == capturedSource.generation,
                  pane.commandHandoffs.turnGeneration == capturedTurnGen,
                  self.canPublishHandoffs(pane, sessionID: sessionID, turnUUID: capturedTurnUUID),
                  let currentLast = pane.hover.turns.last,
                  currentLast.uuid == capturedTurnUUID,
                  !currentLast.interrupted,
                  Self.commandHandoffReplyVersion(for: currentLast) == capturedReplyVersion else {
                return
            }

            guard let markdown else {
                if self.commandHandoffTrackers[pane.id]?.awaitingTurnReply == true {
                    self.scheduleCommandHandoffReload(pane, path: path)
                }
                return
            }

            if let expected = self.commandHandoffTrackers[pane.id]?.expectedStopReply,
               self.commandHandoffTrackers[pane.id]?.awaitingTurnReply == true,
               !markdown.trimmingCharacters(in: .whitespacesAndNewlines).contains(expected) {
                self.scheduleCommandHandoffReload(pane, path: path)
                return
            }

            let extraction = CommandHandoff.extractWithTrace(from: markdown)
            let extracted = extraction.handoffs
            let timestamp = Date().formatted(.iso8601)
            self.commandHandoffLogWriter.write(CommandHandoffLogRecord(
                timestamp: timestamp,
                paneID: capturedSource.paneID,
                sessionID: capturedSource.sessionID,
                turnUUID: capturedTurnUUID,
                turnIndex: capturedTurnIndex,
                replyVersion: capturedReplyVersion,
                replyLength: markdown.count,
                extractedCount: extracted.count,
                events: extraction.trace.events
            ))
            let items = extracted.enumerated().map { idx, handoff in
                SessionCommandItem(
                    id: "\(capturedSource.paneID):\(capturedSource.generation):\(capturedTurnGen):\(capturedTurnUUID):\(capturedReplyVersion):\(idx)",
                    handoff: handoff,
                    source: capturedSource,
                    turnUUID: capturedTurnUUID,
                    turnIndex: capturedTurnIndex,
                    turnGeneration: capturedTurnGen,
                    replyVersion: capturedReplyVersion
                )
            }

            var next = pane.commandHandoffs
            next.items = items
            next.completedTurnUUID = capturedTurnUUID
            next.completedTurnIndex = capturedTurnIndex
            next.completedAtUptime = ProcessInfo.processInfo.systemUptime
            next.replyVersion = capturedReplyVersion
            if pane.commandHandoffs != next {
                pane.commandHandoffs = next
            }
            self.finishAwaitingCommandHandoffReload(for: pane.id)
        }
    }

    func scheduleCommandHandoffReload(_ pane: Pane, path: String) {
        guard let tracker = commandHandoffTrackers[pane.id],
              tracker.awaitingTurnReply,
              tracker.pendingReloadAttempts < Self.commandHandoffMaxReloadAttempts else {
            finishAwaitingCommandHandoffReload(for: pane.id)
            return
        }
        guard commandHandoffReloadWork[pane.id] == nil else { return }

        let generation = pane.commandHandoffs.generation
        let turnGen = pane.commandHandoffs.turnGeneration
        commandHandoffTrackers[pane.id]?.pendingReloadAttempts = tracker.pendingReloadAttempts + 1

        let work = DispatchWorkItem { [weak self, weak pane] in
            MainActor.assumeIsolated {
                guard let self, let pane else { return }
                self.commandHandoffReloadWork[pane.id] = nil
                guard self.pane(id: pane.id) === pane,
                      pane.transcriptPath == path,
                      pane.commandHandoffs.generation == generation,
                      pane.commandHandoffs.turnGeneration == turnGen,
                      self.commandHandoffTrackers[pane.id]?.awaitingTurnReply == true else {
                    return
                }
                self.refreshTurns(pane) { [weak self, weak pane] in
                    guard let self, let pane else { return }
                    if self.commandHandoffTrackers[pane.id]?.awaitingTurnReply == true {
                        self.refreshCommandHandoffs(pane, path: path)
                    }
                }
            }
        }
        commandHandoffReloadWork[pane.id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.commandHandoffReloadDelay, execute: work)
    }
}
