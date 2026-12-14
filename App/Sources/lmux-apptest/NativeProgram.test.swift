import AppKit
import LmuxHooks
import LmuxTerminal
@testable import LmuxUI

private func antigravityStartupReady(app: String?, report: SurfaceView.ProgramStatus.State?,
                                     onboardingChoice: String?, handled: Set<String>) -> Bool {
    (app == "antigravity" && report == .idle)
        || onboardingChoice.map { !handled.contains($0) } == true
}

// @feature: osc7501-agent-status.feature
// @scenario: Antigravity 回報正在等待使用者
@MainActor
func runNativeAntigravity() async -> Int32 {
    let r = Report()
    r.section = "agy-native"
    r.check("first-run onboarding can advance before OSC attaches",
            antigravityStartupReady(app: nil, report: nil, onboardingChoice: "theme", handled: []))
    guard let executable = env["LMUX_AGY_E2E_BIN"], let cwd = env["LMUX_AGY_E2E_CWD"] else {
        print("FAIL  [agy-native] run the live test with App/scripts/apptest.sh --agy-native")
        return 1
    }
    let c = makeController()
    let workspace = c.newWorkspace(cwd: cwd, program: ClaudeCommand.shellQuote(executable))
    let pane = workspace.panes[0]
    guard let terminal = pane.surface else {
        r.check("the live Antigravity terminal launched", false)
        return finish(r, c)
    }
    func onboardingChoice() -> String? {
        let screen = rows(pane).map { $0.trimmingCharacters(in: .whitespaces) }
        if screen.contains("> Yes, I trust this folder") { return "trust" }
        if screen.contains(where: { $0.hasPrefix("> terminal ") && $0.contains("│") }),
           screen.contains(where: { $0.contains("press Enter to continue") }) { return "theme" }
        if screen.contains("Terms of Service & Data Use") {
            if screen.contains("> [x] Yes, I agree to help improve Antigravity CLI by allowing") { return "opt out" }
            if screen.contains(where: { $0.contains("[ ] Yes, I agree to help improve Antigravity CLI") }) {
                let selected = screen.filter { $0.hasPrefix(">") }
                    .map { $0.dropFirst().trimmingCharacters(in: .whitespaces) }
                if screen.contains(where: { $0.range(of: #">\s*\[?Done\b"#, options: .regularExpression) != nil }) { return "done" }
                if selected.contains(where: { $0.hasPrefix("[ ]") }) { return "previous" }
                if selected.contains(where: { $0.hasPrefix("Previous") }) { return "next" }
            }
        }
        return nil
    }
    var handled: Set<String> = []
    for _ in 0..<6 {
        let readyForInput = await waitFor(12) {
            antigravityStartupReady(app: pane.programApp, report: pane.programReport,
                                    onboardingChoice: onboardingChoice(), handled: handled)
        }
        guard readyForInput, !(pane.programApp == "antigravity" && pane.programReport == .idle),
              let choice = onboardingChoice(), handled.insert(choice).inserted else { break }
        // Confirm onboarding only in the empty workspace and disposable profile.
        if choice == "previous" {
            terminal.sendKey(keyCode: 0x7D, codepoint: 0)
        } else if choice == "next" {
            terminal.sendKey(keyCode: 0x7C, codepoint: 0)
        } else {
            terminal.sendKey(keyCode: 0x24, codepoint: 0x0D)
        }
    }
    let ready = await waitFor(5) { pane.programApp == "antigravity" && pane.programReport == .idle }
    let startup = ready ? "" : screenText(pane).lowercased()
    let markers = ["signing in", "not signed in", "login method", "trust", "continue", "error"].filter { startup.contains($0) }
    r.check("the CLI reports idle after OSC negotiation", ready,
            "OSC report: \(String(describing: pane.programReport)), kind: \(pane.programKind ?? "-"), startup: \(markers), handled: \(handled.sorted())")
    if !ready {
        print(rows(pane).filter { !$0.isEmpty && !$0.contains("@") && !$0.contains("👤") }.joined(separator: "\n"))
    }
    let mockProvider = ready && screenText(pane).localizedCaseInsensitiveContains("Gemini API key")
    r.check("the CLI uses the test's Gemini provider", mockProvider)
    guard mockProvider else { return finish(r, c) }
    terminal.sendText("Use the terminal tool to run exactly sleep 4. Do not run any other command.")
    terminal.sendKey(keyCode: 0x24, codepoint: 0x0D)
    let waiting = await waitFor(15) {
        pane.programReport == .blocked && pane.programKind == "permission"
            && pane.agent.state == .needsInput(.permission)
    }
    r.check("the actual approval prompt shows needs input through OSC", waiting,
            "OSC report: \(String(describing: pane.programReport)), kind: \(pane.programKind ?? "-")")
    guard waiting else { return finish(r, c) }
    let safeToApprove = await waitFor(2) {
        let screen = rows(pane).map { $0.trimmingCharacters(in: .whitespaces) }
        return screen.contains("sleep 4") && screen.contains { row in
            row.range(of: #"^>\s*1\.\s+Yes\b"#, options: .regularExpression) != nil
                && !row.localizedCaseInsensitiveContains("always")
        }
    }
    r.check("the dialog offers one-time approval for the test command", safeToApprove,
            rows(pane).filter { row in ["sleep 4", "1.", "always", "reject", "deny"].contains { row.localizedCaseInsensitiveContains($0) } }
                .joined(separator: " | "))
    guard safeToApprove else { return finish(r, c) }
    terminal.sendKey(keyCode: 0x24, codepoint: 0x0D)
    r.check("one-time approval returns the pane to running through OSC", await waitFor(3) {
        pane.programReport == .working && pane.agent.state == .running
    })
    r.check("the approved command returns its result and the turn finishes", await waitFor(10) {
        pane.agent.state == .done && screenText(pane).contains("Approval test complete.")
    })
    return finish(r, c)
}

@MainActor
func checkNativeReporters(_ c: LmuxController, _ r: Report, in directory: URL) async {
    r.section = "osc 7501: native reporters"
    let fm = FileManager.default
    let reporters: [(String, String, AgentKind)] = [
        ("claude", "claude-code", .claude), ("agy", "antigravity", .agy), ("codex", "codex", .codex),
    ]
    let cases = reporters.map { ($0, nil as ClaudeSequence?) }
        + ClaudeSequence.allCases.map { (("claude", "claude-code", AgentKind.claude), Optional($0)) }
    for ((executable, app, agent), sequence) in cases {
        let base = sequence.map { directory.appendingPathComponent($0.rawValue) } ?? directory
        let root = base.appendingPathComponent(executable, isDirectory: true)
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
            if not select.select([pty], [], [], 0.2)[0]:
                continue
            if b"screen-fallback" in os.read(pty, 4096):
                os.write(pty, b"\r\nesc to interrupt")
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
        if agent == .agy, negotiated {
            // @feature: osc7501-agent-status.feature
            // @scenario: OSC 狀態與通知可在未安裝 hook 時運作
            let states: [SurfaceView.ProgramStatus.State] = [.working, .done, .idle, .blocked, .working, .done]
            for state in states {
                c.programStatus(pane, .init(state: state, app: app, foregroundGroup: pane.foregroundPID))
            }
            let notices = c.model.notifications.filter { $0.paneID == pane.id && $0.kind == "done" }
            r.check("an OSC-only turn first observed as blocked gets its own completion",
                    pane.claudeSessionID == nil && pane.agent.state == .done && notices.count == 2)
            c.clearStatus(pane)
        }
        var hook = HookEvent(paneID: pane.id, name: "SessionStart")
        hook.agent = agent
        hook.sessionID = "\(executable)-native-session"
        if agent == .claude { hook.claudePID = pane.foregroundPID }
        if let sequence {
            hook.sessionID = "matrix-\(sequence.rawValue)"
            hook.transcriptPath = root.appendingPathComponent("transcript.jsonl").path
            await checkClaudeSequence(sequence, c, r, pane, root: root, startup: hook)
            c.closeWorkspace(workspace)
            continue
        }
        c.handleHook(hook)
        if agent == .agy {
            _ = fm.createFile(atPath: root.appendingPathComponent("blocked").path, contents: Data())
            r.check("Antigravity's OSC report shows the permission prompt",
                    await waitFor(3) { pane.agent.state == .needsInput(.permission) })
        }
        // @scenario: Claude 回報開始執行沒有開始 hook 的指令
        _ = fm.createFile(atPath: root.appendingPathComponent("working").path, contents: Data())
        let running = await waitFor(3) { pane.agent.state == .running }
        r.check("\(app)'s OSC working report sets the state with hooks installed", running && pane.claudeSessionID == hook.sessionID)
        if agent == .claude, running {
            await checkNativeNotificationOrdering(c, r, pane)
            await checkNativeCommandHandoff(c, r, pane, transcript: root.appendingPathComponent("claude-transcript.jsonl"))
        }
        if running { await checkNativeLifecycle(c, r, pane, app: app, agent: agent) }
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
    app = b"antigravity" if instance == "agy" else b"claude-code"
    def wait(path):
        while not (root / path).exists():
            time.sleep(0.01)
    def report(state):
        os.write(pty, b"\x1b]7501;state=" + state.encode() + b":app=" + app + b"\x07")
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
    if instance in ("second", "nested", "cleared", "published"):
        wait("report-" + instance + "-done")
        report("done")
    if instance == "cleared":
        wait("report-before-ui-clear")
        report("blocked")
        os.write(pty, b"\x1b]7501;?\x07")
        deadline = time.monotonic() + 3
        reply = b""
        while (remaining := deadline - time.monotonic()) > 0:
            if not select.select([pty], [], [], remaining)[0]:
                break
            reply += os.read(pty, 4096)
            if b"\x1b]7501;?:states=" in reply:
                (root / "parsed-before-ui-clear").touch()
                break
    wait("leave-" + instance)
    if instance == "first":
        os.write(pty, b"\x1b]7501;state=done:app=claude-code")
    termios.tcsetattr(pty, termios.TCSANOW, previous)
    """#.write(to: cli, atomically: true, encoding: .utf8)
    chmod(cli.path, 0o755)
    try! """
    #!/bin/bash
    set -m
    '\(cli.path)' first
    read -rs x
    '\(cli.path)' second
    read -rs x
    '\(cli.path)' third
    read -rs x
    /bin/bash -c 'while [[ ! -e "$1" ]]; do /bin/sleep 0.05; done' bash '\(root.path)/leave-nested-shell'
    read -rs x
    """.write(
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
    var session = HookEvent(paneID: pane.id, name: "SessionStart")
    session.source = "compact"
    session.sessionID = "exit-native"
    session.claudePID = originalGroup
    session.claudePGID = originalGroup
    c.handleHook(session)
    touch("report-done")
    let captured = await waitFor(3) { pending != nil }
    r.check("the completion was observed while the original process was foreground",
            captured && pending?.foregroundGroup == originalGroup)
    guard let pending else { return }
    touch("leave-first")
    let firstExited = await waitFor(3) { pane.foregroundPID > 0 && pane.foregroundPID != originalGroup }
    r.check("the shell took the foreground when the reporter exited", firstExited)

    // @scenario: agent 在退出前送出的結尾回報仍可完成回合
    c.programMayBeGone(pane)
    var end = HookEvent(paneID: pane.id, name: "SessionEnd")
    end.sessionID = session.sessionID
    end.claudePGID = originalGroup
    c.handleHook(end)
    receive(pending)
    receive(pending)
    c.checkClaudeStillRunning(pane)
    r.check("the original job's queued completion survives shell resume and session cleanup once",
            pane.agent.state == .done && completions() == 1 && pane.claudeSessionID == nil)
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

    let secondGroup = pane.foregroundPID
    session.source = "startup"
    session.sessionID = "exit-native-second"
    session.claudePID = secondGroup
    session.claudePGID = secondGroup
    c.handleHook(session)
    receive(.init(state: .idle, app: "claude-code", foregroundGroup: secondGroup))
    receive(.init(state: .working, app: "claude-code", foregroundGroup: secondGroup))
    touch("report-second-done")
    let secondCaptured = await waitFor(2) { crossingBoundary?.foregroundGroup == secondGroup }
    r.check("an attributed result awaiting Stop stays pending before exit",
            secondCaptured && pane.agent.state == .running && completions() == before)
    touch("leave-second")
    r.check("a hook-bound OSC-only turn publishes its pending completion once after exit without Stop",
            await waitFor(3) { pane.agent.state == .done && completions() == before + 1 })
    surface.sendText("next\n")
    let thirdStarted = await waitFor(5) { pane.agent.state == .running && pane.foregroundPID != secondGroup }
    let thirdGroup = pane.foregroundPID
    let staleThird = SurfaceView.ProgramStatus(state: .done, app: "claude-code", foregroundGroup: thirdGroup)
    touch("leave-third")
    let thirdExited = await waitFor(5) { pane.agent.state == .idle }

    // @scenario: agent 離開後清除進行中的狀態
    r.check("exiting without done clears running without producing a completion",
            thirdStarted && thirdExited && completions() == before + 1)

    // @scenario: 其他程式無法借用 agent 身分回報
    receive(.init(state: .working, app: "claude-code", foregroundGroup: pane.foregroundPID))
    r.check("the shell cannot report as the departed agent", pane.agent.state == .idle && pane.programApp == nil)

    let outerShell = pane.foregroundPID
    surface.sendText("child-shell\n")
    let nestedShell = await waitFor(5) { pane.foregroundPID > 0 && pane.foregroundPID != outerShell }
    receive(staleThird)
    r.check("a new Bash job is not the shell eligible for a departed reporter's result",
            nestedShell && pane.agent.state == .idle && completions() == before + 1)
    touch("leave-nested-shell")

    let inner = root.appendingPathComponent("inner")
    try! """
    #!/bin/bash
    set -m
    printf '%s' "$$" > '\(root.path)'/"$1-shell"
    '\(cli.path)' "$1"
    read -rs x
    """.write(to: inner, atomically: true, encoding: .utf8)
    let outer = root.appendingPathComponent("outer")
    try! """
    #!/bin/bash
    set -m
    /bin/bash '\(inner.path)' "$1"
    read -rs x
    """.write(to: outer, atomically: true, encoding: .utf8)

    for instance in ["nested", "cleared", "published"] {
        let script = root.appendingPathComponent("launch-\(instance)")
        let shell = instance == "nested" ? outer : inner
        try! """
        #!/bin/sh
        exec /bin/bash '\(shell.path)' '\(instance)'
        """.write(to: script, atomically: true, encoding: .utf8)
        chmod(script.path, 0o755)
        let workspace = c.newWorkspace(select: false, program: script.path)
        defer { c.closeWorkspace(workspace) }
        let reporter = workspace.panes[0]
        let started = await waitFor(5) { reporter.programApp == "claude-code" && reporter.agent.state == .running }
        r.check("\(instance) reporter entered the foreground", started)
        guard started else { continue }
        let reporterGroup = reporter.foregroundPID
        var start = HookEvent(paneID: reporter.id, name: "SessionStart")
        start.sessionID = "exit-\(instance)"
        start.claudePGID = reporterGroup
        c.handleHook(start)
        c.programStatus(reporter, .init(state: .idle, app: "claude-code", foregroundGroup: reporterGroup))
        c.programStatus(reporter, .init(state: .working, app: "claude-code", foregroundGroup: reporterGroup))
        touch("report-\(instance)-done")
        let accepted = await waitFor(2) { reporter.nativeProgramTurn.pendingCompletion != nil }
        func resultCount() -> Int {
            c.model.notifications.filter { $0.paneID == reporter.id && $0.kind == "done" }.count
        }
        r.check("\(instance) reporter has an unpublished completion", accepted && resultCount() == 0)
        if instance == "cleared" {
            var sessionEnd = HookEvent(paneID: reporter.id, name: "SessionEnd")
            sessionEnd.sessionID = start.sessionID
            sessionEnd.claudePGID = reporterGroup
            c.handleHook(sessionEnd)
            let retained = reporter.programApp == nil && reporter.nativeProgramTurn.pendingCompletion != nil
            c.programStatus(reporter, .init(state: .clear, app: "claude-code", foregroundGroup: 0))
            r.check("unattributed clear cannot cancel the original reporter's result",
                    retained && reporter.nativeProgramTurn.pendingCompletion != nil)
            c.programStatus(reporter, .init(state: .clear, app: "claude-code", foregroundGroup: reporterGroup))
            r.check("the foreground reporter's clear cancels an unpublished result after SessionEnd",
                    retained && reporter.nativeProgramTurn.pendingCompletion == nil && reporter.agent.state == .idle)
            if let surface = reporter.surface, let receive = surface.onProgramStatus {
                var delivered = false
                surface.onProgramStatus = { status in
                    receive(status)
                    if status.state == .blocked { delivered = true }
                }
                let parsed = root.appendingPathComponent("parsed-before-ui-clear").path
                touch("report-before-ui-clear")
                // The PTY capability reply acknowledges parsing while mailbox delivery is still queued.
                let deadline = DispatchTime.now() + .seconds(3)
                while !fm.fileExists(atPath: parsed), DispatchTime.now() < deadline { usleep(10_000) }
                let acknowledged = fm.fileExists(atPath: parsed)
                let noticeIDs = c.model.notifications.filter { $0.paneID == reporter.id }.map(\.id)
                c.clearStatus(reporter)
                let staleReportArrived = await waitFor(2) { delivered }
                surface.onProgramStatus = receive
                r.check("Clear Status rejects OSC parsed before its queued callback",
                        acknowledged && staleReportArrived && reporter.agent.state == .idle
                        && c.model.notifications.filter { $0.paneID == reporter.id }.map(\.id) == noticeIDs,
                        "parsed=\(acknowledged) delivered=\(staleReportArrived) state=\(reporter.agent.state)")
            } else {
                r.check("reporter surface installed for the clear-order probe", false)
            }
        } else if instance == "published" {
            var stop = HookEvent(paneID: reporter.id, name: "Stop")
            stop.sessionID = start.sessionID
            stop.claudePGID = reporterGroup
            c.handleHook(stop)
            let published = await waitFor(2) { reporter.agent.state == .done && resultCount() == 1 }
            r.check("the foreground reporter publishes its result before SessionEnd", published)
            var sessionEnd = HookEvent(paneID: reporter.id, name: "SessionEnd")
            sessionEnd.sessionID = start.sessionID
            sessionEnd.claudePGID = reporterGroup
            c.handleHook(sessionEnd)
            var delayed = HookEvent(paneID: reporter.id, name: "PreCompact")
            delayed.sessionID = start.sessionID
            delayed.claudePGID = reporterGroup
            delayed.sentAtNanos = clock_gettime_nsec_np(CLOCK_REALTIME)
            let clearAt = clock_gettime_nsec_np(CLOCK_REALTIME)
            c.programStatus(reporter, .init(state: .clear, app: "claude-code", foregroundGroup: reporterGroup,
                                             observedAtNanos: clearAt))
            r.check("the foreground reporter's clear sets the event cutoff after its result was published",
                    reporter.nativeInvalidatedAtNanos == clearAt)
            c.handleHook(delayed)
            r.check("a hook from before clear leaves the published result and ended session intact",
                    reporter.agent.state == .done && resultCount() == 1 && reporter.claudeSessionID == nil)
        } else {
            let expired = await waitFor(5) { reporter.agent.state == .done }
            r.check("the OSC-only turn stays unpublished while its reporter is still running", expired && resultCount() == 0)
        }
        let shellPID = (try? String(contentsOf: root.appendingPathComponent("\(instance)-shell"), encoding: .utf8))
            .flatMap { pid_t($0) }
        let shellGroup = shellPID.map { getpgid($0) }
        touch("leave-\(instance)")
        let exited = await waitFor(5) { reporter.foregroundPID == shellGroup }
        if instance == "nested" {
            let published = await waitFor(3) { resultCount() == 1 }
            r.check("the original nested shell regains the foreground and publishes the deferred result once",
                    exited && published && reporter.agent.state == .done)
        } else if instance == "published" {
            c.programMayBeGone(reporter)
            r.check("clear preserves the published result and its single notice after the reporter exits",
                    exited && reporter.agent.state == .done && resultCount() == 1)
        } else {
            c.programMayBeGone(reporter)
            r.check("the cancelled result stays gone after the reporter exits", exited && resultCount() == 0
                    && reporter.agent.state == .idle,
                    "shell=\(shellGroup ?? -1) foreground=\(reporter.foregroundPID) state=\(reporter.agent.state) notices=\(resultCount())")
        }
    }

    let agy = root.appendingPathComponent("agy")
    try! fm.copyItem(at: cli, to: agy)
    let jobControl = root.appendingPathComponent("job-control")
    try! """
    #!/bin/sh
    HISTFILE=/dev/null exec /bin/bash --norc --noprofile -i -c "'\(cli.path)' stopped; while :; do
        : > '\(root.path)/awaiting-input'
        read -r x || break
        /bin/rm '\(root.path)/awaiting-input'
        if [[ -e '\(root.path)/switch-to-agy' ]]; then '\(agy.path)' agy; else '\(cli.path)' successor; fi
    done"
    """.write(to: jobControl, atomically: true, encoding: .utf8)
    chmod(jobControl.path, 0o755)
    let job = c.newWorkspace(select: false, program: jobControl.path)
    defer { c.closeWorkspace(job) }
    let suspended = job.panes[0]
    let running = await waitFor(5) { suspended.programApp == "claude-code" && suspended.agent.state == .running }
    r.check("the native reporter is active in a job-control shell", running)
    guard running else { return }
    let group = suspended.programGroup
    var prompt = HookEvent(paneID: suspended.id, name: "UserPromptSubmit")
    prompt.sessionID = "suspended-native"
    prompt.claudePGID = group
    c.handleHook(prompt)
    defer {
        kill(-group, SIGKILL)
        kill(-group, SIGCONT)
    }
    kill(-group, SIGSTOP)
    let shellInFront = await waitFor(5) {
        suspended.foregroundPID > 0 && suspended.foregroundPID != group && c.runningProcess(suspended) == nil
    }
    let detached = await waitFor(2) { suspended.programApp == nil && suspended.agent.state == .idle }
    r.check("quiet foreground replacement detaches without an extra hook or title", shellInFront && detached)
    // The global list drops its oldest notification at the cap. Compare this pane's IDs.
    func paneNotices() -> [NotificationEntry] {
        c.model.notifications.filter { $0.paneID == suspended.id }
    }
    let noticesBeforeStop = paneNotices().map(\.id)
    var lateStop = HookEvent(paneID: suspended.id, name: "Stop")
    lateStop.sessionID = prompt.sessionID
    lateStop.claudePGID = group
    c.handleHook(lateStop)
    r.check("foreground replacement clears a suspended native reporter",
            shellInFront && suspended.programApp == nil && suspended.agent.state == .idle
            && paneNotices().map(\.id) == noticesBeforeStop,
            "shell foreground: \(shellInFront), pane: \(suspended.agent.state)")
    suspended.surface?.sendText("successor\n")
    let successor = await waitFor(5) {
        suspended.programApp == "claude-code" && suspended.programGroup != group && suspended.agent.state == .running
    }
    var lateEnd = HookEvent(paneID: suspended.id, name: "SessionEnd")
    lateEnd.sessionID = prompt.sessionID
    lateEnd.claudePGID = group
    c.handleHook(lateEnd)
    r.check("the old SessionEnd cannot unbind a same-name foreground successor",
            successor && suspended.programApp == "claude-code" && suspended.agent.state == .running)

    let successorGroup = suspended.foregroundPID
    var successorSession = HookEvent(paneID: suspended.id, name: "SessionStart")
    successorSession.sessionID = "explicitly-cleared"
    successorSession.claudePGID = successorGroup
    c.handleHook(successorSession)
    c.programStatus(suspended, .init(state: .clear, app: "claude-code", foregroundGroup: successorGroup))
    touch("leave-successor")
    let successorExited = await waitFor(5) { suspended.foregroundPID > 0 && suspended.foregroundPID != successorGroup }
    try? fm.removeItem(at: root.appendingPathComponent("leave-successor"))
    suspended.surface?.sendText("successor\n")
    let thirdOwnsForeground = await waitFor(5) {
        suspended.programApp == "claude-code" && suspended.programGroup != successorGroup && suspended.agent.state == .running
    }
    lateEnd.sessionID = successorSession.sessionID
    lateEnd.claudePGID = successorGroup
    c.handleHook(lateEnd)
    r.check("clear retains enough ownership history to reject the old SessionEnd",
            successorExited && thirdOwnsForeground && suspended.programApp == "claude-code" && suspended.agent.state == .running)

    guard thirdOwnsForeground else { return }
    let oldGroup = suspended.foregroundPID
    var oldSession = HookEvent(paneID: suspended.id, name: "SessionStart")
    oldSession.sessionID = "old-native-execution"
    oldSession.claudePGID = oldGroup
    c.handleHook(oldSession)
    var oldStop = HookEvent(paneID: suspended.id, name: "Stop")
    oldStop.sessionID = suspended.claudeSessionID
    oldStop.claudePGID = oldGroup
    oldStop.backgroundSubagentIDs = ["old-worker"]
    c.handleHook(oldStop)
    c.programStatus(suspended, .init(state: .done, app: "claude-code", foregroundGroup: oldGroup))
    let wasDeferred = suspended.nativeProgramTurn.pendingCompletion != nil
    touch("leave-successor")
    let detachedWithCompletion = await waitFor(3) {
        suspended.programApp == nil && suspended.foregroundPID != oldGroup
            && suspended.nativeProgramTurn.pendingCompletion != nil
    }
    r.check("the shell retained the old completion before a successor launched", wasDeferred && detachedWithCompletion)
    guard detachedWithCompletion else { return }
    // Let the successor's first report provide the foreground observation in this ordering.
    suspended.nativeForegroundWatch?.cancel()
    suspended.nativeForegroundWatch = nil
    try? fm.removeItem(at: root.appendingPathComponent("leave-successor"))
    let notices = paneNotices().map(\.id)
    suspended.surface?.sendText("successor\n")
    let replacement = await waitFor(5) {
        suspended.programApp == "claude-code" && suspended.programGroup != oldGroup
    }
    r.check("a successor's first OSC discards an already accepted old completion",
            replacement && suspended.nativeProgramTurn.pendingCompletion == nil
            && !suspended.agent.awaitingBackgroundSubagents && suspended.agent.state == .running
            && paneNotices().map(\.id) == notices)
    guard replacement else { return }
    let countBeforeDone = c.model.notifications.count
    let claudeGroup = suspended.foregroundPID
    c.programStatus(suspended, .init(state: .done, app: "claude-code", foregroundGroup: claudeGroup))
    let added = paneNotices().filter { !notices.contains($0.id) }
    r.check("a hook-free same-name successor posts its own completion without the old session",
            suspended.claudeSessionID == nil && suspended.agent.state == .done
            && added.count == 1 && added.first?.kind == "done",
            "global=\(countBeforeDone)→\(c.model.notifications.count) cap=\(AppModel.notificationCap) new=\(added.map(\.kind))")
    var newSession = HookEvent(paneID: suspended.id, name: "SessionStart")
    newSession.sessionID = "before-foreground-switch"
    newSession.claudePGID = claudeGroup
    c.handleHook(newSession)
    touch("leave-successor")
    let shellReturned = await waitFor(3) {
        suspended.programApp == nil && suspended.foregroundPID != claudeGroup
            && fm.fileExists(atPath: root.appendingPathComponent("awaiting-input").path)
    }
    touch("switch-to-agy")
    var successorReport: SurfaceView.ProgramStatus?
    if let surface = suspended.surface, let receive = surface.onProgramStatus {
        surface.onProgramStatus = { report in
            if report.app == "antigravity" { successorReport = report }
            receive(report)
        }
    }
    suspended.surface?.sendText("agy\n")
    let agyStarted = await waitFor(4) {
        suspended.programApp == "antigravity" && suspended.agentKind == .agy
            && suspended.agent.state == .running && suspended.claudeSessionID == nil
    }
    r.check("a hook-free Antigravity job can follow a Claude session without SessionEnd",
            shellReturned && agyStarted,
            "shell=\(shellReturned) pgid=\(suspended.foregroundPID) report=\(successorReport?.foregroundGroup ?? -1)"
            + " agyForeground=\(c.foregroundIs(suspended, app: "agy")) owner=\(suspended.programApp ?? "none")"
            + " session=\(suspended.claudeSessionID ?? "none") state=\(suspended.agent.state)")
}

@MainActor
private func checkNativeLifecycle(_ c: LmuxController, _ r: Report, _ pane: Pane, app: String, agent: AgentKind) async {
    r.section = "osc 7501: lifecycle"
    func report(_ state: SurfaceView.ProgramStatus.State) {
        c.programStatus(pane, .init(state: state, app: app))
    }
    func hook(_ name: String, _ set: (inout HookEvent) -> Void = { _ in }) {
        var event = HookEvent(paneID: pane.id, name: name)
        event.agent = agent
        event.sessionID = pane.claudeSessionID
        set(&event)
        c.handleHook(event)
    }
    func count(_ kind: String) -> Int {
        c.model.notifications.filter { $0.paneID == pane.id && $0.kind == kind }.count
    }
    if agent == .agy {
        for hookFirst in [false, true] {
            if hookFirst { c.clearStatus(pane) }
            hook("Stop") { $0.fullyIdle = false }
            report(.idle)
            report(.done)
            r.check("Antigravity stays running until its background commands finish (hook first: \(hookFirst))",
                    pane.agent.state == .running)
            hook("Stop") { $0.fullyIdle = true }
            r.check("Antigravity releases the pending completion after the idle Stop (hook first: \(hookFirst))",
                    pane.agent.state == .done)
        }
        report(.working)
        let earlier = clock_gettime_nsec_np(CLOCK_REALTIME)
        let before = count("done")
        report(.done)
        let held = pane.nativeProgramTurn.pendingCompletion != nil && pane.agent.state == .running
        await sleepMs(2)
        let later = clock_gettime_nsec_np(CLOCK_REALTIME)
        hook("Stop") {
            $0.sentAtNanos = later
            $0.fullyIdle = true
            $0.lastAssistantMessage = "finished"
        }
        let completed = pane.agent.state == .done && count("done") == before + 1
        r.check("the newer idle Stop releases this turn once", held && completed && earlier < later)
        hook("Stop") {
            $0.sentAtNanos = earlier
            $0.fullyIdle = false
            $0.lastAssistantMessage = "stale"
        }
        r.check("an older background Stop cannot reopen the turn or replace its reply",
                completed && pane.agent.state == .done && count("done") == before + 1
                && pane.nativeProgramTurn.pendingCompletion == nil && !pane.nativeProgramTurn.antigravityBackground
                && pane.nativeProgramTurn.stop?.sentAtNanos == later && c.reply(pane) == "finished")
        return
    }

    report(.working)
    let beforeClear = clock_gettime_nsec_np(CLOCK_REALTIME)
    c.clearStatus(pane)
    r.check("Clear Status detaches the native reporter", pane.programApp == nil)
    hook("Stop") { $0.sentAtNanos = beforeClear }
    r.check("a Stop sent before Clear Status does not restore a cleared result", pane.agent.state == .idle)
    hook("PreCompact") { $0.sentAtNanos = beforeClear }
    r.check("an earlier compaction cannot reopen a manually cleared pane", pane.agent.state == .idle)
    report(.working)
    r.check("Clear Status accepts a fresh identical working report", pane.agent.state == .running)
    let beforeOSCClear = clock_gettime_nsec_np(CLOCK_REALTIME)
    let beforeClearedNotice = count("done")
    report(.clear)
    hook("Stop") { $0.sentAtNanos = beforeOSCClear }
    r.check("OSC clear blocks a late Stop from falling back to hook completion",
            pane.agent.state == .idle && count("done") == beforeClearedNotice)
    hook("UserPromptSubmit")
    report(.working)
    report(.done)
    let beforeSessionClear = clock_gettime_nsec_np(CLOCK_REALTIME)
    let hadPendingCompletion = pane.nativeProgramTurn.pendingCompletion != nil
    hook("SessionStart") { $0.source = "clear" }
    hook("Stop") { $0.sentAtNanos = beforeSessionClear }
    r.check("clearing a session invalidates its accepted but unpublished completion",
            hadPendingCompletion && pane.nativeProgramTurn.pendingCompletion == nil && count("done") == beforeClearedNotice)
    report(.working)

    hook("UserPromptSubmit")
    let oldTime = clock_gettime_nsec_np(CLOCK_REALTIME)
    hook("UserPromptSubmit")
    report(.blocked)
    let oldNotice = c.model.notifications.first
    hook("UserPromptSubmit") { $0.sentAtNanos = oldTime }
    r.check("an older prompt cannot replace the current wait", pane.agent.state == .needsInput(.permission))
    hook("PermissionRequest") {
        $0.sentAtNanos = oldTime
        $0.toolUseID = "previous-turn"
        $0.toolName = "Write"
    }
    r.check("late previous-turn approval details cannot change the current wait", c.model.notifications.first == oldNotice)
    hook("Stop") { $0.sentAtNanos = oldTime; $0.lastAssistantMessage = "previous turn" }
    r.check("a late Stop from a previous turn does not supply a reply", pane.lastReply != "previous turn")

    hook("StopFailure") {
        $0.errorType = "rate_limit"
        $0.lastAssistantMessage = "You've hit your limit · resets 6pm (Asia/Taipei)"
    }
    r.check("usage-limit hook establishes the wait", pane.agent.usageLimitResets != nil)
    hook("Stop") { $0.lastAssistantMessage = "back from the limit" }
    report(.done)
    r.check("a main Stop clears the usage wait and permits OSC completion",
            pane.agent.usageLimitResets == nil && pane.agent.state == .done)

    report(.working)
    hook("StopFailure") {
        $0.errorType = "rate_limit"
        $0.lastAssistantMessage = "You've hit your limit · resets 6pm (Asia/Taipei)"
    }
    report(.done)
    r.check("a completion during a usage wait stays pending", pane.agent.state == .running
            && pane.agent.usageLimitResets != nil)
    await sleepMs(3200)
    hook("PreToolUse") { $0.toolName = "Read" }
    r.check("a tool hook releases completion held by the usage wait",
            pane.agent.usageLimitResets == nil && pane.agent.state == .done)

    hook("UserPromptSubmit")
    report(.working)
    let beforeLateLimit = count("done")
    let limitSentAt = clock_gettime_nsec_np(CLOCK_REALTIME)
    report(.done)
    hook("StopFailure") {
        $0.sentAtNanos = limitSentAt
        $0.errorType = "rate_limit"
        $0.lastAssistantMessage = "You've hit your limit · resets 6pm (Asia/Taipei)"
    }
    hook("Notification") { $0.notificationType = "quota_auto_resume_stale" }
    r.check("a quota hook received after OSC done keeps the previously accepted result",
            await waitFor(5) { pane.agent.state == .done && count("done") == beforeLateLimit + 1 })

    hook("Stop")
    report(.done)
    await sleepMs(20)
    let promptSentAt = clock_gettime_nsec_np(CLOCK_REALTIME)
    await sleepMs(20)
    report(.working)
    let provisionalTurn = pane.nativeProgramTurn.id
    let beforeLatePrompt = count("done")
    report(.done)
    hook("UserPromptSubmit") {
        $0.sentAtNanos = promptSentAt
        $0.claudePGID = pane.foregroundPID
    }
    r.check("a matching start hook promotes the existing provisional turn",
            pane.nativeProgramTurn.expectsStop && pane.nativeProgramTurn.id == provisionalTurn,
            "state=\(pane.agent.state), observed=\(pane.nativeProgramTurn.observedStart), session=\(pane.claudeSessionID != nil), group=\(pane.programGroup) foreground=\(pane.foregroundPID)")
    r.check("the earlier same-turn prompt confirms an OSC-started turn without Stop",
            await waitFor(5) { pane.agent.state == .done && count("done") == beforeLatePrompt + 1 })

    c.clearStatus(pane)
    report(.idle)
    hook("PreCompact")
    let beforeCompact = count("done")
    report(.done)
    r.check("compaction holds an incoming completion", pane.agent.isCompacting && count("done") == beforeCompact)
    hook("PostCompact")
    r.check("the compaction end releases the held completion",
            await waitFor(5) { !pane.agent.isCompacting && pane.agent.state == .done && count("done") == beforeCompact + 1 })

    hook("UserPromptSubmit")
    report(.working)
    let delayedReport = SurfaceView.ProgramStatus(state: .blocked, kind: "permission", app: app)
    hook("Interrupt")
    c.programStatus(pane, delayedReport)
    r.check("a queued OSC from before interruption cannot open a new wait", pane.agent.state == .idle)

    hook("UserPromptSubmit")
    report(.working)
    let countBeforeNoStop = count("done")
    report(.done)
    report(.idle)
    r.check("OSC completion recovers when the prompt's Stop never arrives",
            await waitFor(5) { pane.agent.state == .done && count("done") == countBeforeNoStop + 1 })
    if let basic = c.model.notifications.first(where: { $0.paneID == pane.id && $0.kind == "done" }) {
        c.model.markNotificationsRead(id: basic.id)
        let posts = c.notifier.postedCount
        hook("Stop") { $0.lastAssistantMessage = "Late detail for this completion" }
        let enriched = c.model.notifications.first { $0.id == basic.id }
        r.check("the first late Stop enriches the published notice in place",
                enriched?.message == "Late detail for this completion" && enriched?.date == basic.date
                && enriched?.read == true && c.notifier.postedCount == posts)
    }

    hook("UserPromptSubmit")
    let beforeDoneOnly = count("done")
    report(.done)
    let recovered = await waitFor(5) { pane.agent.state == .done && count("done") == beforeDoneOnly + 1 }
    r.check("a new prompt can recover from just OSC done without an intermediate working report", recovered)
    hook("Stop") { $0.backgroundSubagentIDs = ["later-child"] }
    r.check("background work reported after recovery returns the pane to running", pane.agent.state == .running)
    hook("SubagentStop") { $0.agentID = "later-child" }
    r.check("the late background worker finishes without a second completion notification",
            pane.agent.state == .done && count("done") == beforeDoneOnly + 1)

    for oscFirst in [false, true] {
        report(.working)
        let before = count("failed")
        if oscFirst { report(.error) }
        hook("StopFailure") { $0.errorType = "server_error" }
        if !oscFirst { report(.error) }
        r.check("native failure notifies once (OSC first: \(oscFirst))", pane.failed && count("failed") == before + 1)
    }

    let beforeFallback = count("failed")
    let cli = paths.binDir!.appendingPathComponent("lmux").path
    let cliEnv = ["LMUX_CONTROL_SOCKET": paths.controlSocket, "LMUX_PANE_ID": ""]
    let sent = await runProcess(cli, ["send", "--pane", pane.id, #"screen-fallback\n"#], env: cliEnv)
    let screenStarted = await waitFor(2) { pane.agent.state == .running }
    report(.working)
    report(.error)
    r.check("lmux send's screen fallback starts a fresh native turn before OSC working",
            sent.status == 0 && screenStarted && pane.failed && count("failed") == beforeFallback + 1)

    report(.working)
    let beforeLateBackground = count("done")
    report(.done)
    await sleepMs(1700)
    r.check("an OSC-started turn still waits for a slow background Stop",
            pane.agent.state == .running && count("done") == beforeLateBackground)
    hook("Stop") { $0.backgroundSubagentIDs = ["slow-child"] }
    hook("SubagentStop") { $0.agentID = "slow-child" }
    r.check("the last background worker releases an OSC-started turn once",
            pane.agent.state == .done && count("done") == beforeLateBackground + 1)

    report(.working)
    let beforeUnconfirmedStop = count("done")
    let desktopBeforeStop = c.notifier.postedCount
    async let completionWait = runProcess(cli, ["wait", pane.id, "--until", "done", "--timeout", "5"], env: cliEnv)
    let waiting = await waitFor(2) { c.waits.count == 1 }
    report(.done)
    let completion = await completionWait
    r.check("an OSC-started turn with a missing Stop still releases lmux wait",
            waiting && completion.status == 0 && pane.agent.state == .done)
    r.check("an OSC-started Claude turn does not notify without a main Stop",
            count("done") == beforeUnconfirmedStop && c.notifier.postedCount == desktopBeforeStop)
    report(.idle)
    hook("Stop") { $0.backgroundSubagentIDs = ["after-deadline"] }
    r.check("a background Stop after recovery keeps notification pending",
            pane.agent.state == .running && count("done") == beforeUnconfirmedStop)
    hook("SubagentStop") { $0.agentID = "after-deadline" }
    r.check("a worker revealed after the deadline releases the first notification on finish",
            pane.agent.state == .done && count("done") == beforeUnconfirmedStop + 1)

    report(.working)
    let beforeLateFinalStop = count("done")
    report(.done)
    let recoveredBeforeFinalStop = await waitFor(5) { pane.agent.state == .done }
    r.check("a provisional OSC completion does not publish a generic notice",
            recoveredBeforeFinalStop && count("done") == beforeLateFinalStop)
    for _ in 0..<2 { hook("Stop") { $0.lastAssistantMessage = "Confirmed without background work" } }
    r.check("a late final Stop publishes the saved reply once",
            count("done") == beforeLateFinalStop + 1
            && c.model.notifications.first { $0.paneID == pane.id && $0.kind == "done" }?.message
                == "Confirmed without background work")

    report(.working)
    let beforeReorderedStop = count("done")
    report(.done)
    let parentStopTime = clock_gettime_nsec_np(CLOCK_REALTIME)
    hook("SubagentStop") {
        $0.agentID = "finished-before-delivery"
        $0.sentAtNanos = parentStopTime + 1
    }
    r.check("a child Stop alone does not settle the main turn",
            pane.agent.state == .running && count("done") == beforeReorderedStop)
    hook("Stop") {
        $0.sentAtNanos = parentStopTime
        $0.backgroundSubagentIDs = ["finished-before-delivery", "still-running"]
    }
    r.check("a delayed main Stop does not restart a child that already finished",
            pane.agent.activeSubagents == ["still-running"] && count("done") == beforeReorderedStop)
    hook("SubagentStop") { $0.agentID = "still-running" }
    r.check("the remaining child releases the reordered completion once",
            pane.agent.state == .done && count("done") == beforeReorderedStop + 1)

    report(.working)
    hook("Stop") { $0.lastAssistantMessage = "completed before exit" }
    report(.done)
    report(.clear)
    hook("SessionEnd")
    r.check("SessionEnd preserves a confirmed native completion", pane.agent.state == .done
            && pane.lastReply == "completed before exit" && pane.claudeSessionID == nil)
}

@MainActor
private func checkNativeNotificationOrdering(_ c: LmuxController, _ r: Report, _ pane: Pane) async {
    r.section = "osc 7501: native notification ordering"
    func report(_ state: SurfaceView.ProgramStatus.State, at time: Date = Date()) {
        c.programStatus(pane, .init(state: state, kind: state == .blocked ? "permission" : nil,
                                    app: "claude-code", at: time))
    }
    func permission(_ id: String, tool: String, at sentAtNanos: UInt64? = nil) {
        var hook = HookEvent(paneID: pane.id, name: "PermissionRequest")
        hook.sessionID = pane.claudeSessionID
        hook.toolUseID = id
        hook.toolName = tool
        hook.sentAtNanos = sentAtNanos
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
    let cli = paths.binDir!.appendingPathComponent("lmux").path
    let cliEnv = ["LMUX_CONTROL_SOCKET": paths.controlSocket, "LMUX_PANE_ID": ""]
    let paneID = pane.id
    let answer = await runProcess(cli, ["send", "--pane", paneID, #"y\n"#], env: cliEnv)
    async let nextWait = runProcess(cli, ["wait", paneID, "--until", "needs-you", "--timeout", "3"], env: cliEnv)
    async let anyWait = runProcess(cli, ["wait", paneID, "--until", "any", "--timeout", "3"], env: cliEnv)
    let held = await waitFor(2) { c.waits.count == 2 }
    report(.blocked)
    permission("request-3", tool: "Write")
    let (next, any) = await (nextWait, anyWait)
    r.check("the second wait ends both CLI wait conditions",
            answer.status == 0 && held && next.status == 0 && next.out.hasPrefix("needs input")
            && any.status == 0 && any.out.hasPrefix("needs input"), next.out + next.err + any.out + any.err)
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

    let before = entries("needsInput").count
    report(.working)
    report(.blocked)
    let firstWait = entries("needsInput")
    let earlierRequest = clock_gettime_nsec_np(CLOCK_REALTIME)
    await sleepMs(2)
    report(.working)
    report(.blocked)
    let currentWaits = entries("needsInput")
    r.check("two distinct waits started before the late permission hook",
            firstWait.count == before + 1 && currentWaits.count == before + 2
            && currentWaits.first?.id != firstWait.first?.id && pane.needsInput)
    permission("unseen-request", tool: "Write", at: earlierRequest)
    r.check("a previous wait hook delivered for the first time leaves the second notice unchanged",
            entries("needsInput") == currentWaits, entries("needsInput").prefix(2).map(\.message).joined(separator: " | "))
}

private func writeNativeTurn(_ turn: Int, promptID: String, reply: String, session: String,
                             transcript: URL, lines: inout [Data]) {
    let replyID = "native-reply-\(turn)"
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
}

private enum ClaudeSequence: String, CaseIterable {
    case workingAfterDone, blockedAfterDone, lateStartup, permissionBeforeStartup, idleReminder, previousReply
    case failure, delayedStop, blocked, restored
    case preToolUse = "PreToolUse", permission = "PermissionRequest", prompt = "UserPromptSubmit"
}

// Each sequence needs a new reporter. Prior OSC binding changes how hooks are processed.
@MainActor
private func checkClaudeSequence(_ sequence: ClaudeSequence, _ c: LmuxController, _ r: Report, _ pane: Pane,
                                 root: URL, startup: HookEvent) async {
    r.section = "osc 7501: turn boundaries"
    if sequence != .lateStartup && sequence != .permissionBeforeStartup { c.handleHook(startup) }
    let session = startup.sessionID!
    let transcript = root.appendingPathComponent("transcript.jsonl")
    func hook(_ name: String, _ set: (inout HookEvent) -> Void = { _ in }) {
        var event = HookEvent(paneID: pane.id, name: name)
        event.sessionID = session
        event.transcriptPath = transcript.path
        set(&event)
        c.handleHook(event)
    }
    func report(_ state: SurfaceView.ProgramStatus.State) {
        c.programStatus(pane, .init(state: state, kind: state == .blocked ? "permission" : nil, app: "claude-code"))
    }
    func notices(_ kind: String) -> [NotificationEntry] {
        c.model.notifications.filter { $0.paneID == pane.id && $0.kind == kind }
    }

    switch sequence {
    case .idleReminder:
        report(.working)
        let running = pane.agent.state == .running && pane.programReport == .working && pane.claudeSessionID == session
        hook("Notification") { $0.notificationType = "idle_prompt" }
        let after = pane.agent.state
        report(.working)
        r.check("an idle reminder cannot complete an OSC turn, even before working repeats",
                running && after == .running && pane.agent.state == .running && notices("done").isEmpty)
        report(.idle)
        let idle = pane.agent.state == .idle
        hook("PreCompact")
        let compacting = pane.agent.isCompacting && pane.agent.state == .running
        hook("Notification") { $0.notificationType = "idle_prompt" }
        r.check("the reminder restores idle after compaction without a completion notice",
                idle && compacting && !pane.agent.isCompacting && pane.agent.state == .idle && notices("done").isEmpty)
    case .lateStartup, .permissionBeforeStartup:
        var start = startup
        let group = pane.foregroundPID
        start.claudePGID = group
        start.source = "startup"
        start.sentAtNanos = clock_gettime_nsec_np(CLOCK_REALTIME)
        let unbound = pane.claudeSessionID == nil && pane.programApp == nil && group > 0
        report(.blocked)
        let entries = notices("needsInput")
        let turnID = pane.nativeProgramTurn.id
        let activity = pane.openHUDActivityID
        r.check("OSC waits before first session binding",
                unbound && pane.needsInput && entries.count == 1 && activity != nil)
        if sequence == .permissionBeforeStartup {
            await sleepMs(2)
            hook("PermissionRequest") {
                $0.claudePGID = group
                $0.sentAtNanos = clock_gettime_nsec_np(CLOCK_REALTIME)
                $0.toolName = "Bash"
            }
            r.check("permission binds the same execution without ending the wait",
                    pane.claudeSessionID == session && pane.needsInput && pane.openHUDActivityID == activity)
            c.handleHook(start)
            r.check("startup sent before session binding leaves the wait intact", pane.needsInput)
            await sleepMs(2)
            start.sentAtNanos = clock_gettime_nsec_np(CLOCK_REALTIME)
        }
        let boundEntries = notices("needsInput")
        c.handleHook(start)
        let after = pane.agent.state
        report(.blocked)
        r.check("startup and repeated blocked keep the original wait",
                pane.claudeSessionID == session && pane.foregroundPID == group
                && after == .needsInput(.permission) && pane.agent.state == .needsInput(.permission)
                && boundEntries.map(\.id) == entries.map(\.id) && notices("needsInput") == boundEntries
                && pane.nativeProgramTurn.id == turnID
                && pane.openHUDActivityID == activity)
    case .workingAfterDone, .blockedAfterDone:
        let blocked = sequence == .blockedAfterDone
        r.section = "osc 7501: stale completion"
        let group = pane.foregroundPID
        let cli = paths.binDir!.appendingPathComponent("lmux").path
        let cliEnv = ["LMUX_CONTROL_SOCKET": paths.controlSocket, "LMUX_PANE_ID": ""]
        let id = pane.id
        report(.working)
        report(.done)
        let first = pane.nativeProgramTurn
        r.check("\(sequence.rawValue): only awaiting main Stop, no start hook or child",
                group > 0 && first.pendingCompletion != nil && first.observedStart && !first.expectsStop
                    && first.stop == nil && pane.agent.activeSubagents.isEmpty && !pane.agent.isCompacting
                    && pane.agent.usageLimitResets == nil && pane.agent.state == .running)
        let oldStop = clock_gettime_nsec_np(CLOCK_REALTIME)
        await sleepMs(2)
        report(blocked ? .blocked : .working)
        let expected = blocked ? pane.agent.state == .needsInput(.permission) : pane.agent.state == .running
        async let waitResult = runProcess(cli, ["wait", id, "--until", "done", "--timeout", "5"], env: cliEnv)
        let registered = await waitFor(1) { c.waits.values.contains { $0.target == id } }
        await sleepMs(3500)
        let stillWaiting = c.waits.values.contains { $0.target == id }
        r.check("\(sequence.rawValue): new OSC work outlives previous completion deadline",
                registered && stillWaiting && expected && pane.nativeProgramTurn.id != first.id
                    && pane.nativeProgramTurn.stop == nil && c.reply(pane) == nil
                    && notices("done").isEmpty && notices("needsInput").count == (blocked ? 1 : 0)
                    && (blocked ? pane.agent.state == .needsInput(.permission) && pane.programReport == .blocked
                                : pane.agent.state == .running && pane.programReport == .working)
                    && pane.nativeProgramTurn.pendingCompletion == nil && pane.foregroundPID == group,
                "registered=\(registered) stillWaiting=\(stillWaiting) state=\(pane.agent.state) report=\(String(describing: pane.programReport)) sameTurn=\(pane.nativeProgramTurn.id == first.id)")
        hook("Stop") {
            $0.sentAtNanos = oldStop
            $0.lastAssistantMessage = "stale"
        }
        r.check("a stale Stop cannot supply the next reply", pane.nativeProgramTurn.stop == nil && c.reply(pane) == nil)
        _ = await waitResult
    case .previousReply:
        r.section = "osc 7501: previous reply"
        hook("UserPromptSubmit")
        hook("Stop") { $0.lastAssistantMessage = "OLD" }
        r.check("previousReply: previous turn has a known reply", pane.agent.state == .done && c.reply(pane) == "OLD")
        report(.working)
        let started = pane.agent.state == .running
        report(.blocked)
        let answer = await runProcess(paths.binDir!.appendingPathComponent("lmux").path,
                                      ["wait", pane.id, "--until", "needs-you", "--timeout", "3", "--json"],
                                      env: ["LMUX_CONTROL_SOCKET": paths.controlSocket, "LMUX_PANE_ID": ""])
        let json = (try? JSONSerialization.jsonObject(with: Data(answer.out.utf8))) as? [String: Any] ?? [:]
        r.check("previousReply: OSC-only next wait omits previous turn reply",
                started && answer.status == 0 && json["state"] as? String == "needs input"
                    && json["reply"] as? String == "", answer.out + answer.err)
        hook("Stop") { $0.lastAssistantMessage = "NEW" }
        report(.done)
        r.check("the matching Stop supplies the new reply", pane.agent.state == .done && c.reply(pane) == "NEW")
    case .restored:
        var lines: [Data] = []
        writeNativeTurn(1, promptID: "history", reply: "```lmux-command\necho restored\n```",
                        session: session, transcript: transcript, lines: &lines)
        pane.agent = .restoredDone
        pane.restoredDoneSession = session
        hook("SessionStart") { $0.source = "resume" }
        r.check("a restored completed session still shows its historical command",
                await waitFor(4) { pane.commandHandoffs.items.map(\.handoff.command) == ["echo restored"] })
        report(.working)
        r.check("new OSC work retires the historical command", pane.commandHandoffs.items.isEmpty)
    case .failure:
        hook("StopFailure") { $0.errorType = "server_error" }
        let first = notices("failed")
        let posts = c.notifier.postedCount
        report(.error)
        r.check("first OSC error preserves the hook failure notification",
                first.count == 1 && notices("failed") == first && pane.failed && c.notifier.postedCount == posts)
    case .blocked:
        _ = FileManager.default.createFile(atPath: root.appendingPathComponent("working").path, contents: Data())
        r.check("the reporter starts reading input", await waitFor(3) { pane.agent.state == .running })
        report(.blocked)
        let first = notices("needsInput")
        let sent = await runProcess(paths.binDir!.appendingPathComponent("lmux").path,
                                    ["send", "--pane", pane.id, #"screen-fallback\n"#],
                                    env: ["LMUX_CONTROL_SOCKET": paths.controlSocket, "LMUX_PANE_ID": ""])
        let busy = await waitFor(2) { pane.surface?.activeText()?.contains("esc to interrupt") == true }
        await sleepMs(950) // Let all three screen checks expire.
        let held = pane.needsInput
        report(.blocked)
        r.check("a busy screen and a repeated blocked report preserve the original OSC wait",
                sent.status == 0 && busy && held && pane.needsInput && first.count == 1 && notices("needsInput") == first)
    case .delayedStop:
        report(.working)
        report(.done)
        r.check("OSC recovers the first turn without a prompt hook", await waitFor(5) { pane.agent.state == .done })
        let reply = "Completed\n\n```lmux-command\necho first\n```\n\n## Beat Handoff\nnext: /beat:verify first\n"
        var lines: [Data] = []
        writeNativeTurn(1, promptID: "first", reply: reply, session: session, transcript: transcript, lines: &lines)
        c.refreshTurns(pane)
        let loaded = await waitFor(3) { pane.hover.turns.last?.hasReply == true }
        let early = await waitFor(1) { !pane.commandHandoffs.items.isEmpty }
        hook("Stop") {
            $0.lastAssistantMessage = reply
            $0.backgroundSubagentIDs = ["child"]
        }
        r.check("a refreshed transcript cannot publish before Stop and background completion",
                loaded && !early && pane.agent.state == .running && pane.commandHandoffs.items.isEmpty)
        hook("SubagentStop") { $0.agentID = "child" }
        r.check("the late Stop releases both commands after the child finishes",
                await waitFor(4) { pane.commandHandoffs.items.map(\.handoff.command).sorted() == ["/beat:verify first", "echo first"] })
    case .preToolUse, .permission, .prompt:
        var lines: [Data] = []
        let old = "OLD\n\n```lmux-command\necho old\n```"
        let new = "NEW\n\n```lmux-command\necho new\n```"
        hook("UserPromptSubmit")
        writeNativeTurn(1, promptID: "first", reply: old, session: session, transcript: transcript, lines: &lines)
        hook("Stop") { $0.lastAssistantMessage = old }
        r.check("the hook-only turn publishes its own command",
                await waitFor(4) { pane.commandHandoffs.items.map(\.handoff.command) == ["echo old"] })
        let first = notices("done")
        hook(sequence.rawValue) {
            if sequence != .prompt {
                $0.toolName = "Bash"
                $0.toolUseID = "second"
            }
        }
        let started = sequence == .permission ? pane.needsInput : pane.agent.state == .running
        report(.working)
        let running = pane.agent.state == .running
        report(.done)
        let pending = pane.agent.state == .running && notices("done") == first && pane.commandHandoffs.items.isEmpty
        writeNativeTurn(2, promptID: "second", reply: new, session: session, transcript: transcript, lines: &lines)
        hook("Stop") { $0.lastAssistantMessage = new }
        let last = notices("done")
        r.check("a turn starting with \(sequence.rawValue) waits for its own Stop and preserves the previous notice",
                started && running && pending && first.map(\.message) == ["OLD"] && pane.agent.state == .done
                && last.map(\.message) == ["NEW", "OLD"] && last.last == first.first)
        r.check("\(sequence.rawValue) publishes only the new command",
                await waitFor(4) { pane.commandHandoffs.items.map(\.handoff.command) == ["echo new"] })
    }
}

@MainActor
private func checkNativeCommandHandoff(_ c: LmuxController, _ r: Report, _ pane: Pane, transcript: URL) async {
    r.section = "osc 7501: command handoff"
    let session = pane.claudeSessionID!
    var lines: [Data] = []
    for (turn, oscFirst) in [(1, false), (2, true), (3, false), (4, true), (5, false), (6, false), (7, false), (8, false)] {
        let command = "echo native-\(turn)"
        let beat = "/beat:verify native-\(turn)"
        let reply = "Completed \(command)\n\n```lmux-command\n\(command)\n```\n\n## Beat Handoff\nnext: \(beat)\n"
        let promptID = "native-prompt-\(turn)"
        var prompt = HookEvent(paneID: pane.id, name: "UserPromptSubmit")
        prompt.sessionID = session
        prompt.transcriptPath = transcript.path
        prompt.prompt = promptID
        var stopTime: UInt64?
        if turn == 5 || turn == 6 { c.clearStatus(pane) }
        if turn <= 5 {
            let previousActivity = pane.hudActivity?.id
            let staleStopTime = clock_gettime_nsec_np(CLOCK_REALTIME)
            if turn == 5 { await sleepMs(10) }
            c.handleHook(prompt)
            let hookActivity = pane.openHUDActivityID
            if turn < 5 { c.programStatus(pane, .init(state: .working, app: "claude-code")) }
            r.check("the prompt hook starts a fresh HUD activity that OSC preserves (turn \(turn))",
                    hookActivity != nil && hookActivity != previousActivity && pane.openHUDActivityID == hookActivity)
            if turn == 5 {
                var staleStop = HookEvent(paneID: pane.id, name: "Stop")
                staleStop.sessionID = session
                staleStop.sentAtNanos = staleStopTime
                staleStop.lastAssistantMessage = "stale reply"
                c.handleHook(staleStop)
                r.check("a stale Stop cannot enter the new hook turn before native OSC binds",
                        pane.agent.state == .running && pane.lastReply != "stale reply")
            }
        } else if turn == 8 {
            var tool = HookEvent(paneID: pane.id, name: "PreToolUse")
            tool.sessionID = session
            tool.toolName = "Bash"
            c.handleHook(tool)
            r.check("the first tool hook starts the next hook-only turn", pane.agent.state == .running)
        } else {
            if turn == 7 { stopTime = clock_gettime_nsec_np(CLOCK_REALTIME) }
            let sent = await runProcess(paths.binDir!.appendingPathComponent("lmux").path,
                                        ["send", "--pane", pane.id, #"screen-fallback\n"#],
                                        env: ["LMUX_CONTROL_SOCKET": paths.controlSocket, "LMUX_PANE_ID": ""])
            let started = await waitFor(2) { pane.agent.state == .running }
            r.check("the screen starts the next hook-only turn (\(turn))",
                    sent.status == 0 && started && pane.programApp == nil, sent.err)
        }
        writeNativeTurn(turn, promptID: promptID, reply: reply, session: session, transcript: transcript, lines: &lines)
        var stop = HookEvent(paneID: pane.id, name: "Stop")
        stop.sessionID = session
        stop.transcriptPath = transcript.path
        stop.lastAssistantMessage = reply
        stop.sentAtNanos = stopTime
        let priorNotices = c.model.notifications.filter { $0.paneID == pane.id && $0.kind == "done" }.count
        let priorPosts = c.notifier.postedCount
        if (3...5).contains(turn) { stop.backgroundSubagentIDs = ["native-child"] }
        if !oscFirst { c.handleHook(stop) }
        if turn <= 5 { c.programStatus(pane, .init(state: .done, app: "claude-code")) }
        if turn == 4 {
            // A known hook turn can still declare workers after a slow Stop delivery.
            await sleepMs(1700)
            r.check("a hook-bound completion still waits for a delayed main Stop",
                    pane.agent.state == .running && c.notifier.postedCount == priorPosts)
        }
        if oscFirst { c.handleHook(stop) }
        if (3...5).contains(turn) {
            // @scenario: Claude 主回合完成後仍有背景子 agent
            r.check("background work delays both completion and the command dock",
                    pane.agent.state == .running && pane.commandHandoffs.items.isEmpty
                    && c.model.notifications.filter { $0.paneID == pane.id && $0.kind == "done" }.count == priorNotices
                    && c.notifier.postedCount == priorPosts)
            var child = HookEvent(paneID: pane.id, name: "SubagentStop")
            child.sessionID = session
            child.agentID = "native-child"
            c.handleHook(child)
            r.check("the last background worker releases the pending OSC completion", pane.agent.state == .done)
        }
        let completed = c.model.notifications.filter { $0.paneID == pane.id && $0.kind == "done" }
        r.check("completion posts once with the current reply (turn \(turn))",
                completed.count == priorNotices + 1 && completed.first?.message.contains(command) == true
                && c.notifier.postedCount == priorPosts + 1)
        if turn < 3, let notice = completed.first {
            c.model.markNotificationsRead(id: notice.id)
            c.handleHook(stop)
            let replayed = c.model.notifications.first { $0.id == notice.id }
            r.check("completion replay preserves identity, date and read status (turn \(turn))",
                    replayed?.date == notice.date && replayed?.read == true && replayed?.message == notice.message
                    && c.notifier.postedCount == priorPosts + 1)
        }
        // @scenario: 兩種完成事件順序都只顯示本回合的待確認指令一次
        r.check("the command dock publishes the current turn once (\(turn))",
                await waitFor(4) { pane.commandHandoffs.items.map(\.handoff.command).sorted() == [beat, command].sorted() })
    }
}
