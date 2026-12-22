import AppKit
import LmuxHooks
import LmuxTranscript
@testable import LmuxUI

@MainActor
func runSessionCommandDock(_ requested: [String]) async -> Int32 {
    let cases = [
        "smoke",
        "source-lifecycle",
        "source",
        "parse-log",
        "draft",
        "copy-fallback",
        "handoff-ui",
        "inspector-terminal",
        "documents-preview",
        "layout",
        "accessibility",
        "dock-focus",
        "canvas-material",
        "chrome-material",
    ]

    let targets = requested.isEmpty ? cases : requested
    for name in targets {
        guard cases.contains(name) else {
            print("FAIL  [session-command-dock] unknown case '\(name)'; available: \(cases.joined(separator: ", "))")
            return 2
        }
    }

    var overallExit: Int32 = 0
    for name in targets {
        let code: Int32
        switch name {
        case "smoke":
            code = await runSessionCommandDockSmoke()
        case "source-lifecycle":
            code = await runSessionCommandDockSourceLifecycle()
        case "source":
            code = await runSessionCommandDockSource()
        case "parse-log":
            code = await runSessionCommandDockParseLog()
        case "draft":
            code = await runSessionCommandDockDraft()
        case "copy-fallback":
            code = await runSessionCommandDockCopyFallback()
        case "handoff-ui":
            code = await runSessionCommandDockHandoffUI()
        case "inspector-terminal":
            code = await runSessionCommandDockInspectorTerminal()
        case "documents-preview":
            code = await runSessionCommandDockDocumentsPreview()
        case "layout":
            code = await runSessionCommandDockLayout()
        case "accessibility":
            code = await runSessionCommandDockAccessibility()
        case "dock-focus":
            code = await runSessionCommandDockFocus()
        case "canvas-material":
            code = await runSessionCommandDockCanvasMaterial()
        case "chrome-material":
            code = await runSessionCommandDockChromeMaterial()
        default:
            code = 2
        }
        if code != 0 {
            overallExit = code
        }
    }
    return overallExit
}

@MainActor
func makeSessionCommandDockController(openingDirectories: [String]? = nil) -> LmuxController {
    let dir = paths.stateDir.appendingPathComponent("workspace", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return makeController(openingDirectories: openingDirectories ?? [dir.path])
}

@MainActor
private func runSessionCommandDockSmoke() async -> Int32 {
    let report = Report()
    report.section = "session-command-dock/smoke"
    let controller = makeSessionCommandDockController()

    report.check("root view initialized", controller.root.bounds.width > 0 && controller.root.bounds.height > 0)
    report.check("hook socket listening", FileManager.default.fileExists(atPath: paths.hookSocket))

    let pane = controller.model.selected?.focusedPane
    report.check("initial pane exists", pane != nil)
    if let pane {
        let ready = await sinks.waitReady(pane.id)
        report.check("initial PTY ready", ready)
        let hooked = sendHook(pane: pane.id, hook("SessionStart"))
        report.check("hook socket accepts SessionStart", hooked)
    }

    return finish(report, controller)
}

@MainActor
private func runSessionCommandDockSourceLifecycle() async -> Int32 {
    let report = Report()
    report.section = "session-command-dock/source-lifecycle"
    let controller = makeSessionCommandDockController()

    guard let pane = controller.model.selected?.focusedPane else {
        report.check("initial pane exists", false)
        return finish(report, controller)
    }
    _ = await sinks.waitReady(pane.id)

    let transcriptURL = paths.stateDir.appendingPathComponent("lifecycle.jsonl")
    try? Data().write(to: transcriptURL)
    let tp = transcriptURL.path

    // 1. SessionStart binds Claude source and starts generation.
    let sentStart = sendHook(pane: pane.id, hook("SessionStart", session: "sess-a", "\"source\":\"startup\",\"transcript_path\":\"\(tp)\""))
    let boundStart = await waitFor { pane.claudeSessionID == "sess-a" && pane.commandHandoffs.generation > 0 }
    report.check("SessionStart delivered over socket", sentStart && boundStart)
    report.check("SessionStart binds Claude commandDockPane", controller.model.commandDockPane === pane)
    let gen1 = pane.commandHandoffs.generation
    report.check("initial generation > 0", gen1 > 0)

    // Seed a completed item to verify UserPromptSubmit clears it immediately.
    let seeded = CommandHandoff(command: "pwd", sourceText: "```lmux-command\npwd\n```", kind: .marked)
    let key1 = SessionCommandSourceKey(paneID: pane.id, sessionID: "sess-a", transcriptPath: tp, generation: gen1)
    pane.commandHandoffs.items = [
        SessionCommandItem(id: "seed-1", handoff: seeded, source: key1, turnUUID: "u1", turnIndex: 1, turnGeneration: 1, replyVersion: "a1")
    ]
    pane.commandHandoffs.completedTurnUUID = "u1"

    // 2. UserPromptSubmit immediately clears candidates and increments turnGeneration.
    let turnGenBefore = pane.commandHandoffs.turnGeneration
    _ = sendHook(pane: pane.id, hook("UserPromptSubmit", session: "sess-a", "\"prompt\":\"next\",\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.commandHandoffs.turnGeneration > turnGenBefore }
    report.check("UserPromptSubmit clears items immediately", pane.commandHandoffs.items.isEmpty)
    report.check("UserPromptSubmit advances turnGeneration", pane.commandHandoffs.turnGeneration > turnGenBefore)
    report.check("UserPromptSubmit clears completedTurnUUID", pane.commandHandoffs.completedTurnUUID == nil)

    // 3. Main Stop marks turn stop; SubagentStop does NOT affect main stop or clear main state.
    pane.commandHandoffs.items = [
        SessionCommandItem(id: "seed-2", handoff: seeded, source: key1, turnUUID: "u2", turnIndex: 2, turnGeneration: pane.commandHandoffs.turnGeneration, replyVersion: "a2")
    ]
    pane.commandHandoffs.completedTurnUUID = "u2"
    let turnGenAtStop = pane.commandHandoffs.turnGeneration

    // Same-source compaction preserves valid turn state.
    _ = sendHook(pane: pane.id, hook("PreCompact", session: "sess-a", "\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.lastTool == "Compacting" }
    _ = sendHook(pane: pane.id, hook("SessionStart", session: "sess-a", "\"source\":\"compact\",\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.lastTool == nil }
    report.check("same-source compaction preserves generation", pane.commandHandoffs.generation == gen1)
    report.check("same-source compaction preserves turnGeneration", pane.commandHandoffs.turnGeneration == turnGenAtStop)
    report.check("same-source compaction preserves items", pane.commandHandoffs.items.count == 1)

    // SubagentStop is ignored for main command source.
    _ = sendHook(pane: pane.id, hook("SubagentStop", session: "sess-a", "\"agent_id\":\"sub-1\",\"transcript_path\":\"\(tp)\""))
    await sleepMs(60)
    report.check("SubagentStop leaves main items intact", pane.commandHandoffs.items.count == 1)

    // 4. Resume on the same transcript path updates generation and invalidates old candidates.
    _ = sendHook(pane: pane.id, hook("SessionStart", session: "sess-a", "\"source\":\"resume\",\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.commandHandoffs.generation > gen1 }
    let gen2 = pane.commandHandoffs.generation
    report.check("resume on same path updates generation", gen2 > gen1)
    report.check("resume clears stale items until re-evaluated", pane.commandHandoffs.items.isEmpty)

    // 5. Preview tab (even when another split pane makes Footer fall back to `hudPane`) does NOT borrow Footer's fallback pane.
    let mdURL = paths.stateDir.appendingPathComponent("note.md")
    try? Data("# Preview\n".utf8).write(to: mdURL)
    let rightPane = controller.split(pane, .right)
    if let rightPane {
        _ = await sinks.waitReady(rightPane.id)
        let previewTab = controller.newPreviewTab(mdURL, after: rightPane)
        report.check("preview tab focused -> commandDockPane is nil (does not borrow hudPane)",
                     previewTab != nil && controller.model.hudPane === pane && controller.model.commandDockPane == nil)
        if let previewTab { controller.closePane(previewTab) }
        controller.closePane(rightPane)
    } else {
        report.check("preview tab focused -> commandDockPane is nil (does not borrow hudPane)", false)
    }
    controller.selectTab(pane)
    report.check("returning to Claude tab restores commandDockPane", controller.model.commandDockPane === pane)

    // 6. SessionEnd invalidates candidates.
    let key2 = SessionCommandSourceKey(paneID: pane.id, sessionID: "sess-a", transcriptPath: tp, generation: gen2)
    pane.commandHandoffs.items = [
        SessionCommandItem(id: "seed-3", handoff: seeded, source: key2, turnUUID: "u3", turnIndex: 3, turnGeneration: pane.commandHandoffs.turnGeneration, replyVersion: "a3")
    ]
    _ = sendHook(pane: pane.id, hook("SessionEnd", session: "sess-a", "\"reason\":\"exit\""))
    _ = await waitFor { pane.commandHandoffs.generation > gen2 && pane.claudeSessionID == nil }
    report.check("SessionEnd clears items and advances generation",
                 pane.commandHandoffs.items.isEmpty && pane.commandHandoffs.generation > gen2)
    report.check("SessionEnd clears commandDockPane", controller.model.commandDockPane == nil)

    // 7. Direct process exit (`resetAfterClaude`) invalidates candidates.
    _ = sendHook(pane: pane.id, hook("SessionStart", session: "sess-b", "\"source\":\"startup\",\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.claudeSessionID == "sess-b" }
    let gen3 = pane.commandHandoffs.generation
    let key3 = SessionCommandSourceKey(paneID: pane.id, sessionID: "sess-b", transcriptPath: tp, generation: gen3)
    pane.commandHandoffs.items = [
        SessionCommandItem(id: "seed-4", handoff: seeded, source: key3, turnUUID: "u4", turnIndex: 4, turnGeneration: pane.commandHandoffs.turnGeneration, replyVersion: "a4")
    ]
    controller.resetAfterClaude(pane)
    report.check("resetAfterClaude clears items and advances generation",
                 pane.commandHandoffs.items.isEmpty && pane.commandHandoffs.generation > gen3)

    // 8. Non-Claude pane (Codex) is never treated as commandDockPane, and switching Claude -> Codex without SessionEnd clears stale handoffs.
    let codexTab = controller.newTab(pane)
    if let codexTab {
        _ = await sinks.waitReady(codexTab.id)
        var ev = HookEvent(paneID: codexTab.id, name: "SessionStart")
        ev.agent = .codex
        ev.sessionID = "codex-1"
        ev.transcriptPath = tp
        controller.handleHook(ev)
        report.check("Codex tab is not a Claude commandDockPane", controller.model.commandDockPane == nil)

        // Switch codexTab from a seeded Claude state to Codex without SessionEnd.
        var claudeRebind = HookEvent(paneID: codexTab.id, name: "SessionStart")
        claudeRebind.agent = .claude
        claudeRebind.sessionID = "sess-c"
        claudeRebind.transcriptPath = tp
        claudeRebind.source = "startup"
        controller.handleHook(claudeRebind)
        let keyC = SessionCommandSourceKey(paneID: codexTab.id, sessionID: "sess-c", transcriptPath: tp, generation: codexTab.commandHandoffs.generation)
        codexTab.commandHandoffs.items = [
            SessionCommandItem(id: "seed-c", handoff: seeded, source: keyC, turnUUID: "uc", turnIndex: 1, turnGeneration: codexTab.commandHandoffs.turnGeneration, replyVersion: "ac")
        ]
        var switchToCodex = HookEvent(paneID: codexTab.id, name: "SessionStart")
        switchToCodex.agent = .codex
        switchToCodex.sessionID = "codex-2"
        switchToCodex.transcriptPath = tp
        controller.handleHook(switchToCodex)
        report.check("Claude -> Codex without SessionEnd clears stale handoffs and rendered items",
                     codexTab.commandHandoffs.items.isEmpty
                     && controller.model.commandDockPane == nil
                     && controller.renderedCommandHandoffItems.isEmpty)
    }

    return finish(report, controller)
}

private func jsonlEntry(_ dict: [String: Any]) -> String {
    let data = try! JSONSerialization.data(withJSONObject: dict, options: [])
    return String(decoding: data, as: UTF8.self) + "\n"
}

private func writeJSONL(_ lines: [String], to url: URL) {
    try? Data(lines.joined().utf8).write(to: url)
}

@MainActor
private func runSessionCommandDockSource() async -> Int32 {
    let report = Report()
    report.section = "session-command-dock/source"
    let controller = makeSessionCommandDockController()

    guard let pane = controller.model.selected?.focusedPane else {
        report.check("initial pane exists", false)
        return finish(report, controller)
    }
    _ = await sinks.waitReady(pane.id)

    let tpURL = paths.stateDir.appendingPathComponent("claude-source.jsonl")
    let tp = tpURL.path
    writeJSONL([], to: tpURL)

    _ = sendHook(pane: pane.id, hook("SessionStart", session: "s1", "\"source\":\"startup\",\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.claudeSessionID == "s1" }

    // Turn 1: closed fence written BEFORE main Stop must stay hidden (even if refreshTurns caches the exact file stamp!).
    _ = sendHook(pane: pane.id, hook("UserPromptSubmit", session: "s1", "\"prompt\":\"first\",\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.commandHandoffs.turnGeneration == 1 }

    let longPrefix = String(repeating: "a", count: 460)
    let cmd1 = "echo from-beyond-400"
    let reply1 = "\(longPrefix)\n\n```lmux-command\n\(cmd1)\n```"
    let lines1 = [
        jsonlEntry(["parentUuid": NSNull(), "isSidechain": false, "sessionId": "s1", "type": "user",
                    "message": ["role": "user", "content": "first"], "uuid": "u1", "timestamp": "T1", "turnOrigin": "human"]),
        jsonlEntry(["parentUuid": "u1", "isSidechain": false, "sessionId": "s1", "type": "assistant",
                    "message": ["id": "m1", "role": "assistant", "content": [["type": "text", "text": "```lmux-command\necho tool-preface\n```"]]],
                    "uuid": "as1-pre", "timestamp": "T2"]),
        jsonlEntry(["parentUuid": "as1-pre", "isSidechain": false, "sessionId": "s1", "type": "assistant",
                    "message": ["id": "m1", "role": "assistant", "content": [["type": "tool_use", "id": "tu1", "name": "Bash", "input": ["command": "ls"]]]],
                    "uuid": "as1-tool", "timestamp": "T2"]),
        jsonlEntry(["parentUuid": "as1-tool", "isSidechain": false, "sessionId": "s1", "type": "user",
                    "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": "tu1", "content": "ok"]]],
                    "uuid": "tr1", "timestamp": "T3"]),
        jsonlEntry(["parentUuid": "tr1", "isSidechain": false, "sessionId": "s1", "type": "assistant",
                    "message": ["id": "m2", "role": "assistant", "content": [["type": "text", "text": reply1]]],
                    "uuid": "as1", "timestamp": "T4"]),
    ]
    writeJSONL(lines1, to: tpURL)

    // Force snapshot cache on exact file stamp BEFORE main Stop arrives.
    _ = await controller.loadTurns(pane)
    report.check("closed fence before main Stop stays hidden", pane.commandHandoffs.items.isEmpty)

    // SubagentStop and wrong-session Stop must NOT publish.
    _ = sendHook(pane: pane.id, hook("SubagentStop", session: "s1", "\"agent_id\":\"sub-1\",\"transcript_path\":\"\(tp)\""))
    _ = sendHook(pane: pane.id, hook("Stop", session: "wrong-session", "\"transcript_path\":\"\(tp)\""))
    await sleepMs(120)
    report.check("SubagentStop and stale-session Stop do not publish", pane.commandHandoffs.items.isEmpty)

    // Main Stop arrives AFTER file stamp was already cached -> must re-evaluate cached snapshot and read full reply (>400 chars)!
    _ = sendHook(pane: pane.id, hook("Stop", session: "s1", "\"transcript_path\":\"\(tp)\""))
    let published1 = await waitFor { pane.commandHandoffs.items.map(\.handoff.command) == [cmd1] }
    report.check("main Stop publishes full reply past 400-char replyHead even with same cached FileStamp", published1)
    report.check("preface text before tool call is not published as final handoff",
                 !pane.commandHandoffs.items.contains { $0.handoff.command == "echo tool-preface" })

    // Turn 2: Stop arrives BEFORE final text is written to transcript -> bounded reload picks it up.
    _ = sendHook(pane: pane.id, hook("UserPromptSubmit", session: "s1", "\"prompt\":\"second\",\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.commandHandoffs.turnGeneration == 2 && pane.commandHandoffs.items.isEmpty }
    _ = sendHook(pane: pane.id, hook("Stop", session: "s1", "\"transcript_path\":\"\(tp)\""))
    await sleepMs(80)
    let cmd2 = "echo delayed-write"
    let lines2 = lines1 + [
        jsonlEntry(["parentUuid": "as1", "isSidechain": false, "sessionId": "s1", "type": "user",
                    "message": ["role": "user", "content": "second"], "uuid": "u2", "timestamp": "T5", "turnOrigin": "human"]),
        jsonlEntry(["parentUuid": "u2", "isSidechain": false, "sessionId": "s1", "type": "assistant",
                    "message": ["id": "m3", "role": "assistant", "content": [["type": "text", "text": "```lmux-command\n\(cmd2)\n```"]]],
                    "uuid": "as2", "timestamp": "T6"]),
    ]
    writeJSONL(lines2, to: tpURL)
    let published2 = await waitFor(4) { pane.commandHandoffs.items.map(\.handoff.command) == [cmd2] }
    report.check("bounded reload publishes final text written after Stop", published2)

    // Turn 3: Interrupted turn must not publish.
    _ = sendHook(pane: pane.id, hook("UserPromptSubmit", session: "s1", "\"prompt\":\"third\",\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.commandHandoffs.turnGeneration == 3 && pane.commandHandoffs.items.isEmpty }
    let lines3 = lines2 + [
        jsonlEntry(["parentUuid": "as2", "isSidechain": false, "sessionId": "s1", "type": "user",
                    "message": ["role": "user", "content": "third"], "uuid": "u3", "timestamp": "T7", "turnOrigin": "human"]),
        jsonlEntry(["parentUuid": "u3", "isSidechain": false, "sessionId": "s1", "type": "assistant",
                    "message": ["id": "m4", "role": "assistant", "content": [["type": "text", "text": "```lmux-command\necho interrupted\n```"]]],
                    "uuid": "as3", "timestamp": "T8"]),
        jsonlEntry(["parentUuid": "as3", "isSidechain": false, "sessionId": "s1", "type": "user",
                    "message": ["role": "user", "content": [["type": "text", "text": "[Request interrupted by user]"]]],
                    "uuid": "int3", "timestamp": "T9"]),
    ]
    writeJSONL(lines3, to: tpURL)
    _ = sendHook(pane: pane.id, hook("Stop", session: "s1", "\"transcript_path\":\"\(tp)\""))
    _ = await controller.loadTurns(pane)
    await sleepMs(150)
    report.check("interrupted turn is not published", pane.commandHandoffs.items.isEmpty)

    // Turn 4: New reply with NO commands clears / stays empty.
    _ = sendHook(pane: pane.id, hook("UserPromptSubmit", session: "s1", "\"prompt\":\"fourth\",\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.commandHandoffs.turnGeneration == 4 }
    let lines4 = lines3 + [
        jsonlEntry(["parentUuid": "int3", "isSidechain": false, "sessionId": "s1", "type": "user",
                    "message": ["role": "user", "content": "fourth"], "uuid": "u4", "timestamp": "T10", "turnOrigin": "human"]),
        jsonlEntry(["parentUuid": "u4", "isSidechain": false, "sessionId": "s1", "type": "assistant",
                    "message": ["id": "m5", "role": "assistant", "content": [["type": "text", "text": "All done without commands."]]],
                    "uuid": "as4", "timestamp": "T11"]),
    ]
    writeJSONL(lines4, to: tpURL)
    _ = sendHook(pane: pane.id, hook("Stop", session: "s1", "\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.commandHandoffs.completedTurnUUID == "u4" }
    report.check("reply without commands leaves items empty", pane.commandHandoffs.items.isEmpty)

    // Turn 5 + Tab switching + stale reply read discarded:
    _ = sendHook(pane: pane.id, hook("UserPromptSubmit", session: "s1", "\"prompt\":\"fifth\",\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.commandHandoffs.turnGeneration == 5 }
    let cmd5 = "echo tab-one"
    let lines5 = lines4 + [
        jsonlEntry(["parentUuid": "as4", "isSidechain": false, "sessionId": "s1", "type": "user",
                    "message": ["role": "user", "content": "fifth"], "uuid": "u5", "timestamp": "T12", "turnOrigin": "human"]),
        jsonlEntry(["parentUuid": "u5", "isSidechain": false, "sessionId": "s1", "type": "assistant",
                    "message": ["id": "m6", "role": "assistant", "content": [["type": "text", "text": "```lmux-command\n\(cmd5)\n```"]]],
                    "uuid": "as5", "timestamp": "T13"]),
    ]
    writeJSONL(lines5, to: tpURL)
    _ = sendHook(pane: pane.id, hook("Stop", session: "s1", "\"transcript_path\":\"\(tp)\""))
    let published5 = await waitFor { pane.commandHandoffs.items.map(\.handoff.command) == [cmd5] }
    report.check("turn 5 publishes before tab switch", published5)

    // Tab switch to plain shell tab changes commandDockPane to nil while keeping pane's state.
    let shellTab = controller.newTab(pane)
    if let shellTab {
        _ = await sinks.waitReady(shellTab.id)
        report.check("switching to shell tab sets commandDockPane to nil", controller.model.commandDockPane == nil)
        controller.selectTab(pane)
        report.check("switching back restores pane items", controller.model.commandDockPane?.commandHandoffs.items.map(\.handoff.command) == [cmd5])
    }

    // Rewind removes turn 5 -> clears turn 5 items.
    let rewound = lines4 + [
        jsonlEntry(["type": "last-prompt", "leafUuid": "as4", "explicit": true, "sessionId": "s1"]),
    ]
    writeJSONL(rewound, to: tpURL)
    _ = await controller.loadTurns(pane)
    report.check("rewind dropping active turn clears published items", pane.commandHandoffs.items.isEmpty)

    // Stale late reply read is discarded when a newer UserPromptSubmit advances turnGeneration.
    var delayedContinuation: CheckedContinuation<String?, Never>?
    controller.commandHandoffReplyLoaderForTests = { _, _ in
        await withCheckedContinuation { cont in
            delayedContinuation = cont
        }
    }
    _ = sendHook(pane: pane.id, hook("UserPromptSubmit", session: "s1", "\"prompt\":\"sixth\",\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.commandHandoffs.turnGeneration == 6 }
    let lines6 = lines4 + [
        jsonlEntry(["parentUuid": "as4", "isSidechain": false, "sessionId": "s1", "type": "user",
                    "message": ["role": "user", "content": "sixth"], "uuid": "u6", "timestamp": "T14", "turnOrigin": "human"]),
        jsonlEntry(["parentUuid": "u6", "isSidechain": false, "sessionId": "s1", "type": "assistant",
                    "message": ["id": "m7", "role": "assistant", "content": [["type": "text", "text": "```lmux-command\necho stale-read\n```"]]],
                    "uuid": "as6", "timestamp": "T15"]),
    ]
    writeJSONL(lines6, to: tpURL)
    _ = sendHook(pane: pane.id, hook("Stop", session: "s1", "\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { delayedContinuation != nil }
    // Before delayed read returns, submit turn 7!
    _ = sendHook(pane: pane.id, hook("UserPromptSubmit", session: "s1", "\"prompt\":\"seventh\",\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.commandHandoffs.turnGeneration == 7 }
    controller.commandHandoffReplyLoaderForTests = nil
    delayedContinuation?.resume(returning: "```lmux-command\necho stale-read\n```")
    await sleepMs(80)
    report.check("stale late reply read is discarded after turnGeneration advances", pane.commandHandoffs.items.isEmpty)

    // 10. Duplicate refreshCommandHandoffs calls while reply read is in flight only invoke one read.
    var loaderCallCount = 0
    var dedupCont: CheckedContinuation<String?, Never>?
    controller.commandHandoffReplyLoaderForTests = { _, _ in
        loaderCallCount += 1
        return await withCheckedContinuation { cont in
            dedupCont = cont
        }
    }
    let lines8 = lines4 + [
        jsonlEntry(["parentUuid": "as4", "isSidechain": false, "sessionId": "s1", "type": "user",
                    "message": ["role": "user", "content": "eighth"], "uuid": "u8", "timestamp": "T16", "turnOrigin": "human"]),
        jsonlEntry(["parentUuid": "u8", "isSidechain": false, "sessionId": "s1", "type": "assistant",
                    "message": ["id": "m8", "role": "assistant", "content": [["type": "text", "text": "```lmux-command\necho dedup-ok\n```"]]],
                    "uuid": "as8", "timestamp": "T17"]),
    ]
    writeJSONL(lines8, to: tpURL)
    _ = sendHook(pane: pane.id, hook("Stop", session: "s1", "\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { dedupCont != nil }
    controller.refreshCommandHandoffs(pane, path: tp)
    controller.refreshCommandHandoffs(pane, path: tp)
    await sleepMs(40)
    report.check("concurrent refreshCommandHandoffs deduplicates in-flight reply read", loaderCallCount == 1)
    controller.commandHandoffReplyLoaderForTests = nil
    dedupCont?.resume(returning: "```lmux-command\necho dedup-ok\n```")
    let published8 = await waitFor { pane.commandHandoffs.items.map(\.handoff.command) == ["echo dedup-ok"] }
    report.check("deduplicated reply read still publishes items once resolved", published8)

    // 11. Background subagent <task-notification> UserPromptSubmit mid-turn (with interim text already cached)
    // must preserve HUD activity timing, ignore the stale interim reply, and publish the final reply under the same turn UUID.
    _ = sendHook(pane: pane.id, hook("UserPromptSubmit", session: "s1", "\"prompt\":\"review with subagent\",\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.commandHandoffs.turnGeneration == 8 }
    let turn9Activity = pane.openHUDActivityID
    let lines9Interim = lines8 + [
        jsonlEntry(["parentUuid": "as8", "isSidechain": false, "sessionId": "s1", "type": "user",
                    "message": ["role": "user", "content": "review with subagent"], "uuid": "u9", "timestamp": "T18", "turnOrigin": "human"]),
        jsonlEntry(["parentUuid": "u9", "isSidechain": false, "sessionId": "s1", "type": "assistant",
                    "message": ["id": "m9-pre", "role": "assistant", "content": [["type": "text", "text": "```lmux-command\necho stale-interim\n```"]]],
                    "uuid": "as9-pre", "timestamp": "T19"]),
        jsonlEntry(["parentUuid": "as9-pre", "isSidechain": false, "sessionId": "s1", "type": "assistant",
                    "message": ["id": "m9-pre", "role": "assistant", "content": [["type": "tool_use", "id": "tu9", "name": "Agent", "input": ["description": "review"]]]],
                    "uuid": "as9-tool", "timestamp": "T19"]),
    ]
    writeJSONL(lines9Interim, to: tpURL)
    _ = await controller.loadTurns(pane)
    report.check("turn 9 loaded into hover cache before task-notification", pane.hover.turns.last?.uuid == "u9")

    _ = sendHook(pane: pane.id, hook("UserPromptSubmit", session: "s1",
                                     "\"prompt\":\"<task-notification>\\n<task-id>sub-9</task-id>\\n</task-notification>\",\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.commandHandoffs.turnGeneration == 9 }
    report.check("task-notification UserPromptSubmit mid-turn preserves open HUD activity",
                 turn9Activity != nil && pane.openHUDActivityID == turn9Activity)

    let cmd9Final = "echo after-subagent"
    let reply9Final = "Review passed.\n\n```lmux-command\n\(cmd9Final)\n```"
    let reply9FinalJSON = String(decoding: (try? JSONSerialization.data(withJSONObject: [reply9Final])) ?? Data(), as: UTF8.self)
        .dropFirst().dropLast()
    _ = sendHook(pane: pane.id, hook("Stop", session: "s1",
                                     "\"transcript_path\":\"\(tp)\",\"last_assistant_message\":\(reply9FinalJSON)"))
    await sleepMs(80)
    report.check("stale interim reply before final flush is not published after task-notification",
                 pane.commandHandoffs.items.isEmpty)

    let lines9Final = lines9Interim + [
        jsonlEntry(["parentUuid": "as9-tool", "isSidechain": false, "sessionId": "s1", "type": "user",
                    "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": "tu9", "content": "done"]]],
                    "uuid": "tr9", "timestamp": "T20"]),
        jsonlEntry(["parentUuid": "tr9", "isSidechain": false, "sessionId": "s1", "type": "attachment",
                    "attachment": ["type": "queued_command", "prompt": "<task-notification>done</task-notification>"],
                    "uuid": "att9", "timestamp": "T21"]),
        jsonlEntry(["parentUuid": "att9", "isSidechain": false, "sessionId": "s1", "type": "assistant",
                    "message": ["id": "m9-final", "role": "assistant", "content": [["type": "text", "text": reply9Final]]],
                    "uuid": "as9-final", "timestamp": "T22"]),
    ]
    writeJSONL(lines9Final, to: tpURL)
    let published9 = await waitFor(4) { pane.commandHandoffs.items.map(\.handoff.command) == [cmd9Final] }
    report.check("same-turn final reply after task-notification publishes lmux-command", published9)

    // 12. Same-turn <task-notification> when turn had NO interim text (previousReplyVersion == nil) also publishes.
    _ = sendHook(pane: pane.id, hook("UserPromptSubmit", session: "s1", "\"prompt\":\"no interim text\",\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.commandHandoffs.turnGeneration == 10 }
    let lines10NoText = lines9Final + [
        jsonlEntry(["parentUuid": "as9-final", "isSidechain": false, "sessionId": "s1", "type": "user",
                    "message": ["role": "user", "content": "no interim text"], "uuid": "u10", "timestamp": "T23", "turnOrigin": "human"]),
        jsonlEntry(["parentUuid": "u10", "isSidechain": false, "sessionId": "s1", "type": "assistant",
                    "message": ["id": "m10-tool", "role": "assistant", "content": [["type": "tool_use", "id": "tu10", "name": "Agent", "input": ["description": "check"]]]],
                    "uuid": "as10-tool", "timestamp": "T24"]),
    ]
    writeJSONL(lines10NoText, to: tpURL)
    _ = await controller.loadTurns(pane)
    report.check("turn 10 loaded without reply before task-notification",
                 pane.hover.turns.last?.uuid == "u10" && pane.hover.turns.last?.hasReply == false)
    _ = sendHook(pane: pane.id, hook("UserPromptSubmit", session: "s1",
                                     "\"prompt\":\"<task-notification>\\n<task-id>sub-10</task-id>\\n</task-notification>\",\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.commandHandoffs.turnGeneration == 11 }
    let cmd10 = "echo no-interim-subagent"
    let reply10 = "```lmux-command\n\(cmd10)\n```"
    let lines10Final = lines10NoText + [
        jsonlEntry(["parentUuid": "as10-tool", "isSidechain": false, "sessionId": "s1", "type": "assistant",
                    "message": ["id": "m10-final", "role": "assistant", "content": [["type": "text", "text": reply10]]],
                    "uuid": "as10-final", "timestamp": "T25"]),
    ]
    writeJSONL(lines10Final, to: tpURL)
    _ = sendHook(pane: pane.id, hook("Stop", session: "s1", "\"transcript_path\":\"\(tp)\""))
    let published10 = await waitFor(4) { pane.commandHandoffs.items.map(\.handoff.command) == [cmd10] }
    report.check("same-turn reply after task-notification with nil previousReplyVersion publishes", published10)

    // 13. <task-notification> waking up an already-done pane starts a new HUD activity and publishes the follow-up reply under the same turn UUID.
    let wasDone = pane.agent.state == .done && pane.openHUDActivityID == nil
    _ = sendHook(pane: pane.id, hook("UserPromptSubmit", session: "s1",
                                     "\"prompt\":\"<task-notification>\\n<task-id>bg-shell-10</task-id>\\n</task-notification>\",\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.commandHandoffs.turnGeneration == 12 }
    report.check("task-notification on a done pane opens a new HUD activity and clears old items",
                 wasDone && pane.openHUDActivityID != nil && pane.commandHandoffs.items.isEmpty)
    let cmd10Follow = "echo after-done-wake"
    let lines10Follow = lines10Final + [
        jsonlEntry(["parentUuid": "as10-final", "isSidechain": false, "sessionId": "s1", "type": "user",
                    "message": ["role": "user", "content": "<task-notification>\ndone\n</task-notification>"],
                    "uuid": "tn10", "timestamp": "T26", "turnOrigin": "task_notification"]),
        jsonlEntry(["parentUuid": "tn10", "isSidechain": false, "sessionId": "s1", "type": "assistant",
                    "message": ["id": "m10-follow", "role": "assistant", "content": [["type": "text", "text": "```lmux-command\n\(cmd10Follow)\n```"]]],
                    "uuid": "as10-follow", "timestamp": "T27"]),
    ]
    writeJSONL(lines10Follow, to: tpURL)
    _ = sendHook(pane: pane.id, hook("Stop", session: "s1", "\"transcript_path\":\"\(tp)\""))
    let published10Follow = await waitFor(4) { pane.commandHandoffs.items.map(\.handoff.command) == [cmd10Follow] }
    report.check("follow-up reply after task-notification wake from done publishes new command", published10Follow)

    return finish(report, controller)
}

// @feature: command-handoff-parsing.feature
// @scenario: 應用程式解析回合回覆後將指令解析日誌寫入本機狀態目錄
@MainActor
private func runSessionCommandDockParseLog() async -> Int32 {
    let report = Report()
    report.section = "session-command-dock/parse-log"
    let controller = makeSessionCommandDockController()
    guard let pane = controller.model.selected?.focusedPane else {
        report.check("initial focused pane exists", false)
        return finish(report, controller)
    }
    _ = await sinks.waitReady(pane.id)

    let tmpDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("lmux-parse-log-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let tpURL = tmpDir.appendingPathComponent("parse-log.jsonl")
    let tp = tpURL.path
    let replyText = """
    請在終端機執行以下指令：

    ```lmux-command
    echo hello-parse-log
    ```

    **Step 2：** 我會自己跑 N=2 (持續 60 秒)。
    """
    let lines = [
        jsonlEntry(["parentUuid": NSNull(), "isSidechain": false, "sessionId": "s-log", "type": "user",
                    "message": ["role": "user", "content": "start"], "uuid": "u-log-1", "timestamp": "T1", "turnOrigin": "human"]),
        jsonlEntry(["parentUuid": "u-log-1", "isSidechain": false, "sessionId": "s-log", "type": "assistant",
                    "message": ["id": "m-log-1", "role": "assistant", "content": [["type": "text", "text": replyText]]],
                    "uuid": "a-log-1", "timestamp": "T2"]),
    ]
    writeJSONL(lines, to: tpURL)

    _ = sendHook(pane: pane.id, hook("SessionStart", session: "s-log", "\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.claudeSessionID == "s-log" }
    _ = sendHook(pane: pane.id, hook("UserPromptSubmit", session: "s-log", "\"prompt\":\"start\",\"transcript_path\":\"\(tp)\""))
    _ = await waitFor { pane.commandHandoffs.turnGeneration == 1 }
    _ = sendHook(pane: pane.id, hook("Stop", session: "s-log", "\"transcript_path\":\"\(tp)\""))

    let published = await waitFor { pane.commandHandoffs.items.map(\.handoff.command) == ["echo hello-parse-log"] }
    report.check("turn publishes only marked command", published)

    controller.commandHandoffLogWriter.flush()
    let logURL = controller.paths.commandHandoffLogFile
    let logDirURL = logURL.deletingLastPathComponent()

    var dirStat = stat()
    let dirExists = lstat(logDirURL.path, &dirStat) == 0
    report.check("logs directory has 0700 permissions", dirExists && (dirStat.st_mode & 0o777) == 0o700)

    var fileStat = stat()
    let fileExists = lstat(logURL.path, &fileStat) == 0
    report.check("command-handoff.jsonl has 0600 permissions", fileExists && (fileStat.st_mode & 0o777) == 0o600)

    if let raw = try? String(contentsOf: logURL, encoding: .utf8) {
        let jsonLines = raw.split(whereSeparator: \.isNewline)
        report.check("log file contains at least one JSONL record", !jsonLines.isEmpty)
        if let lastLine = jsonLines.last,
           let data = lastLine.data(using: .utf8),
           let record = try? JSONDecoder().decode(CommandHandoffLogRecord.self, from: data) {
            report.check("record captures paneID and sessionID", record.paneID == pane.id && record.sessionID == "s-log")
            report.check("record captures turnUUID and extractedCount", record.turnUUID == "u-log-1" && record.extractedCount == 1)
            report.check("record includes accepted marked event",
                         record.events.contains { $0.source == .marked && $0.outcome == .accepted && $0.reason == "marked_fence" })
            report.check("record includes skipped excluded_marker_prefix event",
                         record.events.contains { $0.source == .legacy && $0.outcome == .skipped && $0.reason == "excluded_marker_prefix" })
        } else {
            report.check("last JSONL line decodes as CommandHandoffLogRecord", false)
        }
    } else {
        report.check("command-handoff.jsonl is readable", false)
    }

    // Rotation test: small maxBytes rotates active file to .1 (replacing any pre-existing .1) and preserves 0600 permissions.
    let rotFile = tmpDir.appendingPathComponent("rot/command-handoff.jsonl")
    let backupFile = URL(fileURLWithPath: rotFile.path + ".1")
    let rotWriter = CommandHandoffLogWriter(fileURL: rotFile, maxBytes: 256)
    let sampleRecord = CommandHandoffLogRecord(
        timestamp: "2026-12-21T00:00:00Z",
        paneID: "p1",
        sessionID: "s1",
        turnUUID: "u1",
        turnIndex: 1,
        replyVersion: "v1",
        replyLength: 100,
        extractedCount: 1,
        events: [CommandHandoffTraceEvent(source: .marked, outcome: .accepted, reason: "marked_fence", kind: .marked, commandPreview: String(repeating: "a", count: 160))]
    )
    rotWriter.write(sampleRecord)
    rotWriter.write(sampleRecord)
    rotWriter.write(sampleRecord)
    rotWriter.flush()
    report.check("rotation creates .1 backup file", FileManager.default.fileExists(atPath: backupFile.path))
    report.check("active log file exists after rotation", FileManager.default.fileExists(atPath: rotFile.path))
    var postRotStat = stat()
    let postRotOk = lstat(rotFile.path, &postRotStat) == 0 && (postRotStat.st_mode & 0o777) == 0o600
    report.check("active log file preserves 0600 permissions after rotation", postRotOk)

    // Silent failure degradation on unwritable path (file in place of parent directory).
    let blockingFile = tmpDir.appendingPathComponent("not-a-dir")
    try? Data("x".utf8).write(to: blockingFile)
    let badWriter = CommandHandoffLogWriter(fileURL: blockingFile.appendingPathComponent("command-handoff.jsonl"))
    badWriter.write(sampleRecord)
    badWriter.flush()
    report.check("unwritable log path degrades silently without crashing", true)

    return finish(report, controller)
}
