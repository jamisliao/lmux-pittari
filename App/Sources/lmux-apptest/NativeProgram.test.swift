import AppKit
import LmuxHooks
import LmuxTerminal
@testable import LmuxUI

@MainActor
func checkNativeReporters(_ c: LmuxController, _ r: Report, in directory: URL) async {
    r.section = "osc 7501: native reporters"
    let fm = FileManager.default
    let reporters: [(String, String, AgentKind)] = [
        ("claude", "claude-code", .claude), ("agy", "antigravity", .agy), ("codex", "codex", .codex),
    ]
    for (executable, app, agent) in reporters {
        let root = directory.appendingPathComponent(executable, isDirectory: true)
        try! fm.createDirectory(at: root, withIntermediateDirectories: true)
        let cli = root.appendingPathComponent(executable)
        let launcher = root.appendingPathComponent("launch")
        let body = #"""
        #!/usr/bin/python3
        import os, pathlib, select, sys, time, tty

        root = pathlib.Path(sys.argv[0]).parent
        pty = os.open("/dev/tty", os.O_RDWR)
        tty.setraw(pty)
        if "\#(app)" != "codex":
            os.write(pty, b"\x1b]7501;?\x07")
            if not select.select([pty], [], [], 3)[0] or not os.read(pty, 4096).startswith(b"\x1b]7501;?"):
                sys.exit(1)
        (root / "ready").touch()
        for state in ("blocked", "working") if "\#(app)" == "antigravity" else ("working",):
            while not (root / state).exists():
                time.sleep(0.02)
            os.write(pty, b"\x1b]7501;state=" + state.encode() + b":kind=permission:app=\#(app)\x07")
        while True:
            time.sleep(0.2)
        """#
        try! body.write(to: cli, atomically: true, encoding: .utf8)
        chmod(cli.path, 0o755)
        try! "#!/bin/bash\nset -m\n'\(cli.path)'\n".write(to: launcher, atomically: true, encoding: .utf8)
        chmod(launcher.path, 0o755)
        let workspace = c.newWorkspace(select: false, program: launcher.path)
        let pane = workspace.panes[0]
        let negotiated = await waitFor(5) { fm.fileExists(atPath: root.appendingPathComponent("ready").path) }
        if agent == .codex {
            // @feature: osc7501-agent-status.feature
            // @scenario: Codex 直接回報狀態
            _ = fm.createFile(atPath: root.appendingPathComponent("working").path, contents: Data())
            let reported = await waitFor(3) { pane.codexReport == .working && pane.agent.state == .running }
            r.check("Codex can report through its PTY without querying or binding a session", negotiated && reported
                    && pane.claudeSessionID == nil)
            c.closeWorkspace(workspace)
            continue
        }
        r.check("\(app) negotiated on its PTY", negotiated)
        var hook = HookEvent(paneID: pane.id, name: "SessionStart")
        hook.agent = agent
        hook.sessionID = "\(executable)-native-session"
        c.handleHook(hook)
        if agent == .agy {
            // @feature: osc7501-agent-status.feature
            // @scenario: Antigravity 回報正在等待使用者
            _ = fm.createFile(atPath: root.appendingPathComponent("blocked").path, contents: Data())
            r.check("Antigravity's OSC report shows the permission prompt",
                    await waitFor(3) { pane.agent.state == .needsInput(.permission) })
        }
        // @scenario: Claude 回報開始執行沒有開始 hook 的指令
        _ = fm.createFile(atPath: root.appendingPathComponent("working").path, contents: Data())
        let running = await waitFor(3) { pane.agent.state == .running }
        r.check("\(app)'s OSC working report sets the state with hooks installed", running && pane.claudeSessionID == hook.sessionID)
        if agent == .claude, running {
            checkNativeNotificationOrdering(c, r, pane)
            await checkNativeCommandHandoff(c, r, pane, transcript: root.appendingPathComponent("claude-transcript.jsonl"))
        }
        c.closeWorkspace(workspace)
    }
    await checkNativeReporterExit(c, r, in: directory.appendingPathComponent("native-exit", isDirectory: true))
}

@MainActor
private func checkNativeReporterExit(_ c: LmuxController, _ r: Report, in root: URL) async {
    r.section = "osc 7501: native reporter exit"
    let fm = FileManager.default
    try! fm.createDirectory(at: root, withIntermediateDirectories: true)
    let cli = root.appendingPathComponent("claude")
    let launcher = root.appendingPathComponent("launch")
    try! #"""
    #!/usr/bin/python3
    import os, pathlib, select, sys, termios, time, tty

    root = pathlib.Path(sys.argv[0]).parent
    instance = sys.argv[1]
    pty = os.open("/dev/tty", os.O_RDWR)
    previous = termios.tcgetattr(pty)
    tty.setraw(pty)
    def wait(path):
        while not (root / path).exists():
            time.sleep(0.01)
    def report(state):
        os.write(pty, b"\x1b]7501;state=" + state.encode() + b":app=claude-code\x07")
    if instance == "second":
        os.write(pty, b"\x07")
    os.write(pty, b"\x1b]7501;?\x07")
    if select.select([pty], [], [], 3)[0]:
        os.read(pty, 4096)
    report("working")
    if instance == "first":
        report("blocked")
        wait("report-done")
        report("done")
    wait("leave-" + instance)
    if instance == "first":
        os.write(pty, b"\x1b]7501;state=done:app=claude-code")
    termios.tcsetattr(pty, termios.TCSANOW, previous)
    """#.write(to: cli, atomically: true, encoding: .utf8)
    chmod(cli.path, 0o755)
    try! "#!/bin/bash\nset -m\n'\(cli.path)' first\nread -rs x\n'\(cli.path)' second\nread -rs x\n".write(
        to: launcher, atomically: true, encoding: .utf8
    )
    chmod(launcher.path, 0o755)
    let workspace = c.newWorkspace(select: false, program: launcher.path)
    let pane = workspace.panes[0]
    defer { c.closeWorkspace(workspace) }
    guard let surface = pane.surface, let receive = surface.onProgramStatus else {
        r.check("reporter surface installed", false)
        return
    }
    var pending: SurfaceView.ProgramStatus?
    var crossingBoundary: SurfaceView.ProgramStatus?
    var sawWorking = false
    surface.onProgramStatus = { status in
        if status.state == .done {
            if pending == nil {
                pending = status
            } else {
                crossingBoundary = status
                receive(status)
            }
        } else {
            receive(status)
            if status.state == .working, pane.agent.state == .running { sawWorking = true }
        }
    }
    func touch(_ name: String) {
        _ = fm.createFile(atPath: root.appendingPathComponent(name).path, contents: Data())
    }
    func completions() -> Int {
        c.model.notifications.filter { $0.paneID == pane.id && $0.kind == "done" }.count
    }
    // @feature: osc7501-agent-status.feature
    // @scenario: OSC 狀態與通知可在未安裝 hook 時運作
    let waiting = await waitFor(5) { pane.agent.state == .needsInput(.permission) }
    r.check("OSC-only reporter publishes working and the wait without a hook", waiting && sawWorking && pane.claudeSessionID == nil
            && c.model.notifications.filter { $0.paneID == pane.id && $0.kind == "needsInput" }.count == 1)
    guard waiting else { return }
    let originalGroup = pane.foregroundPID
    touch("report-done")
    let captured = await waitFor(3) { pending != nil }
    r.check("the completion was observed while the original process was foreground",
            captured && pending?.foregroundGroup == originalGroup)
    guard let pending else { return }
    touch("leave-first")
    let firstExited = await waitFor(3) { pane.foregroundPID > 0 && pane.foregroundPID != originalGroup }
    r.check("the shell took the foreground when the reporter exited", firstExited)

    // @scenario: agent 在退出前送出的結尾回報仍可完成回合
    receive(pending)
    receive(pending)
    r.check("the original job's queued completion survives shell resume once", pane.agent.state == .done && completions() == 1)
    surface.sendText("next\n")
    let secondRunning = await waitFor(5) { pane.agent.state == .running && pane.foregroundPID != originalGroup }
    r.check("the next job with the same app name is running on its own", secondRunning)
    guard secondRunning else { return }

    // @scenario: 同名 agent 接手後忽略上一個執行的完成回報
    let before = completions()
    receive(pending)
    r.check("a queued report from the old job cannot complete the new job", pane.agent.state == .running && completions() == before)
    // @scenario: 前景更替期間歸屬不明的完成回報不會套用
    r.check("a real OSC split between two foreground jobs stays unattributed",
            crossingBoundary?.foregroundGroup == 0 && pane.agent.state == .running && completions() == before)

    // @scenario: agent 離開後清除進行中的狀態
    touch("leave-second")
    r.check("exiting without done clears running without producing a completion",
            await waitFor(5) { pane.agent.state == .idle } && completions() == before)

    // @scenario: 其他程式無法借用 agent 身分回報
    receive(.init(state: .working, app: "claude-code", foregroundGroup: pane.foregroundPID))
    r.check("the shell cannot report as the departed agent", pane.agent.state == .idle && pane.programApp == nil)
}

@MainActor
private func checkNativeNotificationOrdering(_ c: LmuxController, _ r: Report, _ pane: Pane) {
    r.section = "osc 7501: native notification ordering"
    func report(_ state: SurfaceView.ProgramStatus.State) {
        c.programStatus(pane, .init(state: state, kind: state == .blocked ? "permission" : nil, app: "claude-code"))
    }
    func permission(_ id: String, tool: String) {
        var hook = HookEvent(paneID: pane.id, name: "PermissionRequest")
        hook.sessionID = pane.claudeSessionID
        hook.toolUseID = id
        hook.toolName = tool
        c.handleHook(hook)
    }
    func entries(_ kind: String) -> [NotificationEntry] {
        c.model.notifications.filter { $0.paneID == pane.id && $0.kind == kind }
    }

    // @feature: osc7501-agent-status.feature
    // @scenario: hook 和回報描述同一次狀態轉換
    report(.blocked)
    let firstID = entries("needsInput").first?.id
    permission("request-1", tool: "Bash")
    r.check("OSC first: the permission hook fills the original notification",
            entries("needsInput").count == 1 && entries("needsInput").first?.id == firstID
            && entries("needsInput").first?.message == "Permission: Bash")

    // @scenario: 前一次核准的晚到 hook 不會改寫下一次等待
    report(.working)
    report(.blocked)
    r.check("a new OSC wait produces a second notification", entries("needsInput").count == 2)
    let second = entries("needsInput").first
    permission("request-1", tool: "Bash")
    r.check("a repeat of the previous permission hook does not update the current notice",
            entries("needsInput").count == 2 && entries("needsInput").first == second)

    // @scenario: 重送同一次等待不會新增通知
    c.userTyped(pane)
    report(.blocked)
    r.check("keypress and repeated blocked retain the current wait", entries("needsInput").count == 2 && pane.needsInput)

    // @scenario: 未回報進行中仍可辨認第二次核准
    permission("request-2", tool: "Read")
    permission("request-3", tool: "Write")
    report(.blocked)
    r.check("distinct permission IDs produce separate waits without another working report",
            entries("needsInput").count == 3 && entries("needsInput").first?.message == "Permission: Write")

    report(.working)
    permission("request-4", tool: "Edit")
    report(.blocked)
    r.check("hook first: permission details arrive with the initial OSC notification",
            entries("needsInput").count == 4 && entries("needsInput").first?.message == "Permission: Edit")

    report(.working)
    var stop = HookEvent(paneID: pane.id, name: "Stop")
    stop.sessionID = pane.claudeSessionID
    stop.lastAssistantMessage = "Completed in Claude"
    c.handleHook(stop)
    r.check("an active native session waits for OSC to publish completion", entries("done").isEmpty)
    report(.done)
    let done = entries("done").first
    r.check("hook first: the native completion uses the saved reply once",
            entries("done").count == 1 && done?.message == "Completed in Claude")
    report(.idle)
    // @scenario: 回合完成後的閒置回報保留結果
    r.check("idle after completion preserves the result", pane.agent.state == .done && entries("done").first == done)
}

@MainActor
private func checkNativeCommandHandoff(_ c: LmuxController, _ r: Report, _ pane: Pane, transcript: URL) async {
    r.section = "osc 7501: command handoff"
    let session = pane.claudeSessionID!
    var lines: [Data] = []
    for (turn, oscFirst) in [(1, false), (2, true), (3, false)] {
        let command = "echo native-\(turn)"
        let beat = "/beat:verify native-\(turn)"
        let reply = "```lmux-command\n\(command)\n```\n\n## Beat Handoff\nnext: \(beat)\n"
        let promptID = "native-prompt-\(turn)"
        let replyID = "native-reply-\(turn)"
        var prompt = HookEvent(paneID: pane.id, name: "UserPromptSubmit")
        prompt.sessionID = session
        prompt.transcriptPath = transcript.path
        prompt.prompt = promptID
        c.handleHook(prompt)
        c.programStatus(pane, .init(state: .working, app: "claude-code"))
        for (role, id, parent, text) in [
            ("user", promptID, turn == 1 ? NSNull() as Any : "native-reply-\(turn - 1)", promptID),
            ("assistant", replyID, promptID as Any, reply),
        ] {
            let content: Any = role == "assistant" ? [["type": "text", "text": text]] as Any : text
            let line: [String: Any] = [
                "parentUuid": parent, "isSidechain": false, "sessionId": session, "type": role,
                "message": ["role": role, "content": content], "uuid": id, "timestamp": "T\(turn)",
            ]
            lines.append(try! JSONSerialization.data(withJSONObject: line) + Data([10]))
        }
        try! lines.reduce(into: Data()) { $0.append($1) }.write(to: transcript, options: .atomic)
        var stop = HookEvent(paneID: pane.id, name: "Stop")
        stop.sessionID = session
        stop.transcriptPath = transcript.path
        stop.lastAssistantMessage = reply
        if turn == 3 { stop.backgroundSubagentIDs = ["native-child"] }
        if !oscFirst { c.handleHook(stop) }
        c.programStatus(pane, .init(state: .done, app: "claude-code"))
        if oscFirst { c.handleHook(stop) }
        if turn == 3 {
            // @scenario: Claude 主回合完成後仍有背景子 agent
            r.check("background work delays both completion and the command dock",
                    pane.agent.state == .running && pane.commandHandoffs.items.isEmpty)
            var child = HookEvent(paneID: pane.id, name: "SubagentStop")
            child.sessionID = session
            child.agentID = "native-child"
            c.handleHook(child)
            r.check("the last background worker releases the pending OSC completion", pane.agent.state == .done)
        }
        // @scenario: 兩種完成事件順序都只顯示本回合的待確認指令一次
        r.check("the command dock publishes the current turn once (\(turn))",
                await waitFor(4) { pane.commandHandoffs.items.map(\.handoff.command).sorted() == [beat, command].sorted() })
    }
}
