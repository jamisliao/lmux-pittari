import Foundation

/// Activity explicitly attributed to a child and its parent session.
public struct SubagentActivity: Sendable, Equatable, Identifiable {
    public let id: String
    public let sessionID: String
    public internal(set) var name: String
    public internal(set) var startedAt: Date?
    public internal(set) var endedAt: Date?
    public internal(set) var isRunning = true
    public internal(set) var inputTokens: Int?
    public internal(set) var outputTokens: Int?
    public internal(set) var timingFromTranscript = false

    public func elapsed(at now: Date) -> TimeInterval? {
        guard let startedAt, let end = isRunning ? now : endedAt else { return nil }
        return max(0, end.timeIntervalSince(startedAt))
    }
}

struct SubagentActivities: Sendable, Equatable {
    private static let recentLimit = 16

    private struct Entry: Sendable, Equatable {
        var activity: SubagentActivity
        var start: UInt64?
        var observedFinish: UInt64?
        var correctedFinish: UInt64?
        var hasExactFinish = false

        var completionTime: UInt64? { correctedFinish ?? observedFinish }
    }

    private var provider: AgentKind?
    private var sessionID: String?
    private var sessionStart: UInt64?
    private var sessionEnded = false
    private var parentStop: UInt64?
    private var evictedThrough: UInt64?
    private var entries: [String: Entry] = [:]
    private var recent: [String] = []
    // Claude also sends stop hooks for internal work such as prompt suggestions. Keep
    // unpaired stops briefly so a delayed start or attributable transcript can confirm them.
    private var unpairedStops: [String: Entry] = [:]
    private var unpairedOrder: [String] = []
    private(set) var isTracking = false

    var activities: [SubagentActivity] {
        let running = entries.values.filter(\.activity.isRunning).sorted {
            ($0.start ?? 0, $0.activity.id) < ($1.start ?? 0, $1.activity.id)
        }
        let completed = recent.reversed().compactMap { entries[$0] }.sorted {
            ($0.completionTime ?? 0) > ($1.completionTime ?? 0)
        }
        return (running + completed).map(\.activity)
    }

    var runningCount: Int { entries.values.count(where: \.activity.isRunning) }

    mutating func record(_ event: HookEvent) {
        guard let sid = event.sessionID, !sid.isEmpty else { return }
        let sent = event.sentAtNanos
        if let sent, let sessionStart, sent < sessionStart { return }
        let sameSession = sid == sessionID && event.agent == provider
        if !event.isSubagent, event.kind == .sessionStart, !sameSession || sessionEnded || event.source == "clear" {
            self = Self()
            sessionID = sid
            provider = event.agent
            sessionStart = sent
        } else if sessionID == nil, event.kind != .sessionEnd {
            sessionID = sid
            provider = event.agent
            // A first observed child can be delivered ahead of its older matching start.
            if !event.isSubagent { sessionStart = sent }
        }
        guard sid == sessionID, event.agent == provider, !sessionEnded else { return }

        switch event.kind {
        case .sessionStart where !event.isSubagent && event.source != "compact":
            finishRunning(before: sent)
        case .sessionEnd where !event.isSubagent:
            entries.removeAll()
            recent.removeAll()
            unpairedStops.removeAll()
            unpairedOrder.removeAll()
            sessionEnded = true
        case .subagentStart, .subagentStop:
            guard let id = event.agentID, !id.isEmpty else { return }
            isTracking = true
            if event.kind == .subagentStart {
                start(id, sessionID: sid, name: event.agentType, sent: sent)
            } else {
                finish(id, sessionID: sid, name: event.agentType, sent: sent, exact: true)
            }
        case .stop where !event.isSubagent && event.fullyIdle != false:
            reconcile(event.backgroundSubagentIDs ?? [], sessionID: sid, sent: sent)
        case .stopFailure, .interrupt:
            if !event.isSubagent { reconcile([], sessionID: sid, sent: sent) }
        default:
            break
        }
    }

    mutating func finishRunning(before boundary: UInt64? = nil) {
        guard let sessionID else { return }
        for (id, entry) in entries where entry.activity.isRunning {
            // A same-session startup hook can arrive after a child that began later.
            if let boundary, let start = entry.start, start > boundary { continue }
            finish(id, sessionID: sessionID, name: nil, sent: nil, exact: false)
        }
    }

    func hasCompletion(_ id: String) -> Bool {
        unpairedStops[id] != nil || entries[id]?.activity.isRunning == false
    }

    func stopped(_ id: String, after parentStop: HookEvent) -> Bool {
        guard parentStop.sessionID == sessionID, parentStop.agent == provider,
              let snapshot = parentStop.sentAtNanos, let entry = entries[id] ?? unpairedStops[id],
              entry.hasExactFinish, let finishedAt = entry.completionTime else { return false }
        return finishedAt > snapshot
    }

    func hasTracked(_ id: String) -> Bool {
        entries[id] != nil || unpairedStops[id] != nil
    }

    func isRunning(_ id: String) -> Bool {
        entries[id]?.activity.isRunning == true
    }

    mutating func recordUsage(sessionID: String, id: String, inputTokens: Int?, outputTokens: Int?,
                              observedStart: Date?, observedEnd: Date?, agentType: String?) {
        guard sessionID == self.sessionID, var entry = entries[id] ?? unpairedStops[id] else { return }
        if let inputTokens, inputTokens >= 0 { entry.activity.inputTokens = inputTokens }
        if let outputTokens, outputTokens >= 0 { entry.activity.outputTokens = outputTokens }
        if entry.activity.name == id, let agentType { entry.activity.name = agentType }
        if entry.activity.isRunning {
            if entry.activity.startedAt == nil, let observedStart {
                entry.activity.startedAt = observedStart
                entry.activity.timingFromTranscript = true
            }
            entries[id] = entry
            return
        }
        let start = entry.activity.startedAt ?? observedStart
        let end = entry.activity.endedAt ?? observedEnd
        if let start, let end, end >= start {
            entry.activity.startedAt = start
            entry.activity.endedAt = end
            entry.activity.timingFromTranscript = entry.start == nil || !entry.hasExactFinish
        }
        if unpairedStops[id] != nil {
            guard entry.activity.inputTokens != nil || entry.activity.outputTokens != nil || observedStart != nil else { return }
            removeUnpaired(id)
            retainCompletion(id, entry: entry)
        } else {
            entries[id] = entry
        }
    }

    private func initial(_ id: String, sessionID: String, name: String?) -> Entry {
        Entry(activity: SubagentActivity(id: id, sessionID: sessionID, name: name.flatMap { $0.isEmpty ? nil : $0 } ?? id))
    }

    private mutating func start(_ id: String, sessionID: String, name: String?, sent: UInt64?) {
        if var entry = entries[id] ?? unpairedStops[id] {
            if !entry.activity.isRunning, let sent, let observedFinish = entry.observedFinish, sent > observedFinish {
                // A replay cannot reopen it. The tracker retains one row for each child ID.
                return
            }
            if entry.start == nil, let sent {
                entry.start = sent
                entry.activity.startedAt = Self.date(sent)
                if entry.activity.isRunning || entry.hasExactFinish { entry.activity.timingFromTranscript = false }
            }
            if let name, !name.isEmpty { entry.activity.name = name }
            if unpairedStops[id] != nil {
                removeUnpaired(id)
                retainCompletion(id, entry: entry)
            } else {
                entries[id] = entry
            }
            return
        }
        if let sent, let evictedThrough, sent <= evictedThrough { return }
        if let sent, let parentStop, sent <= parentStop { return }
        guard runningCount < PaneAgent.subagentCap else { return }
        var entry = initial(id, sessionID: sessionID, name: name)
        entry.activity.startedAt = Self.date(sent)
        entry.start = sent
        entries[id] = entry
    }

    private mutating func finish(_ id: String, sessionID: String, name: String?, sent: UInt64?, exact: Bool) {
        if entries[id] == nil, let sent, let evictedThrough, sent <= evictedThrough { return }
        var entry = entries[id] ?? unpairedStops[id] ?? initial(id, sessionID: sessionID, name: name)
        if let sent, let start = entry.start, sent < start { return }
        if !entry.activity.isRunning {
            if entry.activity.name == id, let name, !name.isEmpty { entry.activity.name = name }
            // The explicit Stop may arrive after a newer parent list already inferred it finished.
            if exact, !entry.hasExactFinish, let sent {
                entry.activity.endedAt = Self.date(sent)
                entry.correctedFinish = sent
                entry.hasExactFinish = true
                if entry.start != nil { entry.activity.timingFromTranscript = false }
            }
            if unpairedStops[id] != nil { unpairedStops[id] = entry }
            else { entries[id] = entry }
            return
        }
        entry.activity.isRunning = false
        entry.activity.endedAt = exact ? Self.date(sent) : nil
        entry.observedFinish = sent
        entry.hasExactFinish = exact && sent != nil
        if let name, !name.isEmpty { entry.activity.name = name }
        if exact, provider == .claude, entries[id] == nil {
            unpairedStops[id] = entry
            unpairedOrder.append(id)
            if unpairedOrder.count > PaneAgent.subagentCap {
                unpairedStops.removeValue(forKey: unpairedOrder.removeFirst())
            }
        } else {
            retainCompletion(id, entry: entry)
        }
    }

    private mutating func removeUnpaired(_ id: String) {
        unpairedStops.removeValue(forKey: id)
        unpairedOrder.removeAll { $0 == id }
    }

    private mutating func retainCompletion(_ id: String, entry: Entry) {
        entries[id] = entry
        recent.append(id)
        if recent.count > Self.recentLimit,
           let oldest = recent.min(by: { (entries[$0]?.completionTime ?? 0) < (entries[$1]?.completionTime ?? 0) }) {
            recent.removeAll { $0 == oldest }
            if let discarded = entries.removeValue(forKey: oldest)?.completionTime {
                evictedThrough = max(evictedThrough ?? 0, discarded)
            }
        }
    }

    private mutating func reconcile(_ running: [String], sessionID: String, sent: UInt64?) {
        // A list older than the evicted completions cannot distinguish their IDs from new children.
        if let sent, let evictedThrough, sent <= evictedThrough { return }
        if let sent, let parentStop, sent <= parentStop { return }
        if let sent { parentStop = sent }
        let ids = Set(running.prefix(PaneAgent.subagentCap))
        if !ids.isEmpty { isTracking = true }
        guard isTracking else { return }
        for (id, entry) in entries where entry.activity.isRunning && !ids.contains(id) {
            finish(id, sessionID: sessionID, name: nil, sent: sent, exact: false)
        }
        for id in ids.sorted() where entries[id] == nil && runningCount < PaneAgent.subagentCap {
            if let unpaired = unpairedStops[id], let stopped = unpaired.completionTime, let sent, stopped > sent {
                removeUnpaired(id)
                retainCompletion(id, entry: unpaired)
            } else {
                removeUnpaired(id)
                entries[id] = initial(id, sessionID: sessionID, name: nil)
            }
        }
    }

    private static func date(_ nanos: UInt64?) -> Date? {
        nanos.map { Date(timeIntervalSince1970: Double($0) / 1_000_000_000) }
    }
}
