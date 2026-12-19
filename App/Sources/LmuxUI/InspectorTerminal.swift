import AppKit
import LmuxTerminal

extension LmuxController {
    private static var interactiveInspectorShell: String {
        let shellPointer = getpwuid(getuid())?.pointee.pw_shell
        let accountShell = shellPointer.map { String(cString: $0) }
        let shell = accountShell.flatMap { path in
            path.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: path) ? path : nil
        } ?? "/bin/sh"
        return ClaudeCommand.shellQuote(shell) + " -i"
    }

    var visibleInspectorTerminal: SurfaceView? {
        guard model.inspectorVisible, model.inspectorTab == .terminal,
              root?.rightInspectorHost.isHidden == false,
              let terminal = model.selected?.inspectorTerminal,
              terminal.window === window else { return nil }
        return terminal
    }

    var focusedInspectorTerminal: SurfaceView? {
        guard let terminal = visibleInspectorTerminal, window.firstResponder === terminal else { return nil }
        return terminal
    }

    func openInspectorTerminal(in workspace: Workspace, command: String? = nil, focus: Bool = true) {
        guard model.workspaces.contains(where: { $0 === workspace }),
              workspace.inspectorTerminal == nil, let app = runtime.app else { return }
        let centralDirectory = workspace.focusedPane?.reportedWorkingDirectory
        let workspaceDirectories = workspace.startingDirectory.map { [$0] }
            ?? workspace.panes.compactMap { $0.surface == nil ? nil : $0.cwd }
        let cwd = ([centralDirectory].compactMap { $0 } + workspaceDirectories + [LmuxConfig.workingDirectory()])
            .first { path in
                var directory: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &directory)
                    && directory.boolValue
            }
        let shellCommand = command ?? (headless ? "/bin/sh -i" : Self.interactiveInspectorShell)
        let terminal = SurfaceView(app: app, options: SurfaceOptions(command: shellCommand, workingDirectory: cwd))
        guard terminal.surface != nil else { return }
        terminal.onFocusChange = { [weak self, weak terminal] focused in
            guard let terminal else { return }
            self?.updateSecureInputFocus(terminal, focused: focused)
            // AppKit finalizes the responder change after the surface's notification.
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.didShutdown else { return }
                self.refreshPaneChrome()
            }
        }
        terminal.focusDidChange(false)
        terminal.setOcclusion(visible: false)
        workspace.inspectorTerminal = terminal
        if focus, workspace === model.selected, model.inspectorTab == .terminal {
            pendingInspectorTerminalFocus = terminal
        }
    }

    func updateInspectorTerminalVisibility() {
        let attached = visibleInspectorTerminal
        let visible = windowShown ? attached : nil
        if let visible, pendingInspectorTerminalFocus === visible {
            pendingInspectorTerminalFocus = nil
            window.makeFirstResponder(visible)
        }
        for workspace in model.workspaces {
            guard let terminal = workspace.inspectorTerminal else { continue }
            let shown = terminal === visible
            if terminal.occlusionVisible != shown { terminal.setOcclusion(visible: shown) }
            if terminal !== attached, window.firstResponder === terminal { focusCurrent() }
            terminal.focusDidChange(terminal === attached && terminal.windowIsKey && window.firstResponder === terminal)
        }
    }

    /// Shell names alone cannot distinguish an idle prompt from a shell running a foreground job.
    func inspectorTerminalRunningProcess(_ terminal: SurfaceView) -> String? {
        let foreground = terminal.foregroundPID
        if foreground > 0, let pid = ClaudeProcess.representative(ofGroup: foreground) {
            return inspectorTerminalRunningProcess(foreground: foreground, representative: pid,
                                                   needsConfirmQuit: terminal.needsConfirmQuit)
        }
        return terminal.needsConfirmQuit ? "a process" : nil
    }

    func inspectorTerminalRunningProcess(foreground: pid_t, representative pid: pid_t,
                                         needsConfirmQuit: @autoclosure () -> Bool) -> String? {
        let name = ClaudeProcess.name(pid) ?? "a process"
        guard ClaudeProcess.shells.contains(name), !needsConfirmQuit(),
              isInspectorSessionShell(pid, foreground: foreground) else { return name }
        // A shell can run a child in its own foreground group when job control is off.
        switch ClaudeProcess.groupStatus(foreground, childOf: pid) {
        case .gone: return isInteractiveInspectorShell(pid, name: name) ? nil : name
        case .live(let child): return ClaudeProcess.name(child) ?? "a process"
        case .unknown: return "a process"
        }
    }

    private func isInteractiveInspectorShell(_ pid: pid_t, name: String) -> Bool {
        // An exec can preserve the session and process group. Only recognize the
        // Inspector's interactive launch arguments, including Ghostty integration.
        guard let argv = ClaudeProcess.arguments(pid), let argv0 = argv.first else { return false }
        let executable = argv0.hasPrefix("-") ? String(argv0.dropFirst()) : argv0
        guard ClaudeProcess.shells.contains((executable as NSString).lastPathComponent), name != "login" else { return false }
        switch argv.dropFirst() {
        case ["-i"]: return true
        case ["--posix", "-i"]: return name == "bash"
        case ["--execute", "use ghostty *", "-i"]: return name == "nu"
        default: return false
        }
    }

    private func isInspectorSessionShell(_ pid: pid_t, foreground: pid_t) -> Bool {
        let session = getsid(pid)
        if foreground == session { return true }
        // Ghostty's macOS login wrapper leads the session. The interactive shell can
        // lead a separate group, but a nested shell job is not a direct child of login.
        guard pid == foreground, session > 0 else { return false }
        var shell = proc_bsdinfo()
        let shellSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &shell, shellSize) == shellSize,
              shell.pbi_ppid == UInt32(session) else { return false }

        // The login process can have different credentials, so proc_name may not see it.
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, session]
        var leader = kinfo_proc()
        let leaderSize = MemoryLayout<kinfo_proc>.size
        var size = leaderSize
        guard sysctl(&mib, UInt32(mib.count), &leader, &size, nil, 0) == 0,
              size == leaderSize else { return false }
        return withUnsafeBytes(of: &leader.kp_proc.p_comm) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) == "login"
        }
    }

    func requestCloseInspectorTerminal(_ terminal: SurfaceView) {
        guard model.workspaces.contains(where: { $0.inspectorTerminal === terminal }) else { return }
        guard !headless, inspectorTerminalRunningProcess(terminal) != nil else {
            closeInspectorTerminal(terminal)
            return
        }
        let alert = NSAlert()
        alert.messageText = "關閉終端機？"
        alert.informativeText = "關閉後會結束執行中的程序。"
        alert.addButton(withTitle: "關閉")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        let restoreInspectorFocus = window.firstResponder === terminal
        alert.beginSheetModal(for: window) { [weak self, weak terminal] response in
            guard let self, let terminal else { return }
            if response == .alertFirstButtonReturn {
                self.closeInspectorTerminal(terminal)
            } else if restoreInspectorFocus, self.visibleInspectorTerminal === terminal {
                self.window.makeFirstResponder(terminal)
                terminal.inputContext?.activate()
            }
        }
    }

    func closeInspectorTerminal(_ terminal: SurfaceView, restoringFocus: Bool = true) {
        guard let workspace = model.workspaces.first(where: { $0.inspectorTerminal === terminal }) else { return }
        workspace.inspectorTerminal = nil
        if restoringFocus, window?.firstResponder === terminal { focusCurrent() }
        let foreground = terminal.foregroundPID
        if foreground > 0 { killpg(foreground, SIGHUP) }
        terminal.focusDidChange(false)
        terminal.removeFromSuperview()
        terminal.close()
    }
}
