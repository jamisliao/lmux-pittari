import AppKit
import GhosttyKit
import LmuxTerminal
@testable import LmuxUI

@MainActor
func runInspectorTerminalWindow() async -> Int32 {
    let report = Report()
    report.section = "inspector-terminal/window"
    let controller = makeController()
    report.check("the headless window is excluded from Mission Control",
                 controller.window.collectionBehavior.contains(.transient))
    guard let workspace = controller.model.selected else {
        report.check("the workspace exists", false)
        return finish(report, controller)
    }

    controller.showInspectorTab(.preview)
    controller.openInspectorTerminal(in: workspace, command: "/bin/sh")
    guard let right = workspace.inspectorTerminal else {
        report.check("created an Inspector surface", false)
        return finish(report, controller)
    }
    report.check("an Inspector shell created behind another tab starts unfocused",
                 !right.focused && !right.occlusionVisible)
    // SwiftUI can insert the surface into its host before AppKit attaches that host.
    let root = controller.root!
    let host = root.rightInspectorHost
    root.layoutSubtreeIfNeeded()
    host.removeFromSuperview()
    controller.showInspectorTab(.terminal)
    host.layoutSubtreeIfNeeded()
    let mountedOffWindow = await inspectorTerminalWait {
        right.isDescendant(of: host) && right.window == nil
    }
    // Let the representable's deferred update run while the host is still detached.
    await withCheckedContinuation { continuation in
        DispatchQueue.main.async { continuation.resume() }
    }
    report.check("the Inspector surface mounts before its host attaches to the window",
                 mountedOffWindow && controller.pendingInspectorTerminalFocus === right)
    root.addSubview(host)
    let mounted = await inspectorTerminalWait {
        controller.visibleInspectorTerminal === right && controller.window.firstResponder === right
    }
    report.check("the Inspector takes keyboard focus when opened", mounted,
                 mounted ? "" : "attached=\(right.window === controller.window) "
                    + "visible=\(controller.visibleInspectorTerminal === right) "
                    + "pending=\(controller.pendingInspectorTerminalFocus === right) "
                    + "responder=\(controller.window.firstResponder === right)")
    right.focusDidChange(false)
    controller.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: controller.window))
    report.check("a key-window event refreshes Ghostty focus on the Inspector responder", right.focused)

    let didEndSheet = Notification(name: NSWindow.didEndSheetNotification, object: controller.window)
    controller.windowDidEndSheet(didEndSheet)
    // The real delegate restores focus on the next main-queue turn.
    await withCheckedContinuation { continuation in
        DispatchQueue.main.async { continuation.resume() }
    }
    report.check("ending a sheet preserves the active Inspector responder",
                 controller.window.firstResponder === right && right.focused)

    if let centralPane = workspace.focusedPane, let menuItem = controller.undoSendMenuItem {
        controller.pendingUndo = PendingUndo(paneID: centralPane.id, prompt: "central prompt",
                                             deadline: Date().addingTimeInterval(10), sinceOffset: 0)
        report.check("Edit disables Undo Send while the Inspector is focused",
                     !controller.validateMenuItem(menuItem))
        await cmd("z", window: controller.window)
        report.check("Command-Z in the Inspector leaves the central Undo Send available",
                     controller.pendingUndo?.paneID == centralPane.id && !centralPane.busy)
        controller.clearPendingUndo()
    } else {
        report.check("the central pane and Undo Send menu exist", false)
    }

    if let central = workspace.focusedPane, let tab = controller.newTab(central, select: false) {
        controller.window.makeFirstResponder(right)
        controller.closePane(tab)
        report.check("closing a background central tab preserves Inspector keyboard focus",
                     controller.window.firstResponder === right && right.focused)
    } else {
        report.check("created a background central tab", false)
    }

    let closeItem = NSMenuItem(title: "", action: #selector(LmuxController.menuClosePane(_:)), keyEquivalent: "")
    report.check("the close menu names its focused Inspector target",
                 controller.validateMenuItem(closeItem) && closeItem.title == "Close Inspector Terminal")
    let findItem = NSMenuItem(title: "", action: #selector(LmuxController.menuFind(_:)), keyEquivalent: "")
    controller.menuFind(nil)
    report.check("Inspector focus disables central search without opening its find bar",
                 !controller.validateMenuItem(findItem) && workspace.focusedPane?.view.overlay.findBar == nil &&
                 controller.window.firstResponder === right)

    controller.secureKeyboardEntry = true
    var target = ghostty_target_s()
    target.tag = GHOSTTY_TARGET_SURFACE
    var action = ghostty_action_s()
    action.tag = GHOSTTY_ACTION_SECURE_INPUT
    action.action.secure_input = GHOSTTY_SECURE_INPUT_ON
    let acceptedOn = controller.runtime.actionHandler?(target, action, right) == true && right.passwordInput
    action.action.secure_input = GHOSTTY_SECURE_INPUT_OFF
    let acceptedOff = controller.runtime.actionHandler?(target, action, right) == true && !right.passwordInput
    report.check("ending a password entry leaves manual Secure Keyboard Entry enabled",
                 acceptedOn && acceptedOff && controller.secureKeyboardEntry && controller.wantsSecureInput)
    controller.secureKeyboardEntry = false
    if let central = workspace.focusedPane?.surface {
        controller.setAutomaticSecureInput(true, for: central)
        report.check("an unfocused password prompt does not change secure input for the Inspector",
                     !controller.wantsSecureInput)
        controller.window.makeFirstResponder(central)
        report.check("returning to a password prompt restores temporary secure input",
                     controller.wantsSecureInput && !controller.secureKeyboardEntry)
        controller.setAutomaticSecureInput(false, for: central)
    }

    if let pane = workspace.focusedPane {
        controller.assumeAppActive = true
        controller.window.makeFirstResponder(right)
        let posted = controller.notifier.postedCount
        controller.notify(text: "Central pane alert", title: nil, paneID: pane.id)
        report.check("Inspector focus leaves a central pane notification unread",
                     !pane.isFocused && pane.unread == 1 && controller.notifier.postedCount == posted + 1 &&
                     controller.model.notifications.first?.read == false)
        controller.schedulePaneChrome(pane)
        controller.flushPaneChrome()
        report.check("a deferred central chrome refresh preserves the unread notification",
                     !pane.isFocused && pane.unread == 1 && controller.model.notifications.first?.read == false)
        controller.focusCurrent()
        report.check("returning to the central terminal marks its notification read",
                     pane.unread == 0 && controller.model.notifications.first?.read == true)
        controller.assumeAppActive = false
    }
    let other = controller.newWorkspace(select: false)
    controller.setSelection([workspace.id, other.id], anchor: workspace.id)
    controller.sidebarEscapeArmed = true
    await click(right, at: NSPoint(x: 40, y: 40))
    await type("\u{1b}", window: controller.window)
    report.check("an Inspector click leaves Escape with the terminal and preserves sidebar selection",
                 controller.window.firstResponder === right && controller.model.isMultiSelection)
    controller.clearMultiSelection()

    controller.window.makeFirstResponder(right)
    controller.windowShownOverride = false
    controller.windowDidChangeOcclusionState(Notification(name: NSWindow.didChangeOcclusionStateNotification,
                                                          object: controller.window))
    report.check("occlusion suspends rendering while the key window retains Ghostty keyboard focus",
                 !right.occlusionVisible && right.focused)
    controller.windowShownOverride = true
    controller.windowDidChangeOcclusionState(Notification(name: NSWindow.didChangeOcclusionStateNotification,
                                                          object: controller.window))
    report.check("showing the window restores rendering without moving Inspector keyboard focus",
                 right.occlusionVisible && right.focused && controller.window.firstResponder === right)
    controller.windowShownOverride = nil
    return finish(report, controller)
}

@MainActor
func runInspectorTerminalCloseConfirmation() async -> Int32 {
    let report = Report()
    report.section = "inspector-terminal/close-confirmation"
    let config = paths.stateDir.appendingPathComponent("lmux-config")
    guard LmuxConfig.configFile == config else {
        report.check("the close-confirmation config is in the isolated state directory", false)
        return 1
    }
    let controller = makeController()
    let workspace = controller.newWorkspace(program: "/bin/sh")
    guard let pane = workspace.focusedPane, let central = pane.surface else {
        report.check("the workspace has a central shell", false)
        return finish(report, controller)
    }
    controller.openInspectorTerminal(in: workspace, command: "/bin/sh")
    guard let right = workspace.inspectorTerminal else {
        report.check("the Inspector surface exists", false)
        return finish(report, controller)
    }
    let ready = await inspectorTerminalWait { central.foregroundPID > 0 && right.foregroundPID > 0 }
    report.check("both shells are ready", ready)
    let shellGroup = right.foregroundPID
    right.sendText("/bin/sh -c '/bin/sleep 60; echo finished'\n")
    let nested = await inspectorTerminalWait {
        let group = right.foregroundPID
        guard group > 0, group != shellGroup,
              let pid = ClaudeProcess.representative(ofGroup: group) else { return false }
        return ClaudeProcess.name(pid).map(ClaudeProcess.shells.contains) == true
    }
    report.check("only the Inspector has a busy shell-named foreground job",
                 nested && controller.runningProcess(pane) == nil)
    let inspectorGroup = right.foregroundPID
    let peer = ClaudeProcess.representative(ofGroup: inspectorGroup)
    let reportedGroup = peer.flatMap(LmuxController.terminalForegroundGroup)
    report.check("the Inspector peer needs cross-pane opt-in independently of external send",
                 nested && reportedGroup == inspectorGroup &&
                 controller.accessDenial(controller.resolveCaller(token: nil, peerPID: peer.map(Int.init)), to: pane.id,
                                         allowExternal: true, allowCrossPane: false) == .crossPaneDenied,
                 "group=\(inspectorGroup), peer=\(peer ?? 0), peer tty group=\(reportedGroup ?? 0)")
    if let peer {
        // No Ask payload is supplied. Check the origin gate without creating a pending request.
        let denial = controller.handleAskCreate(["pane": pane.id, "_peerpid": Int(peer)])
        report.check("the Ask origin gate enforces the Inspector cross-pane restriction before parsing a request",
                     controller.allowExternalSend && !controller.allowCrossPaneSend &&
                     (denial["error"] as? String)?.contains("allowCrossPaneSend") == true)
    }
    report.check("the quit confirmation includes the hidden Inspector job",
                 controller.quitConfirmationWorkspaceTitles.last == workspace.title &&
                 controller.quitConfirmationWorkspaceTitles.count == controller.panesNeedingQuitConfirmation.count + 1)
    controller.requestCloseWorkspaces([workspace])
    let card = pane.view.overlay.card
    report.check("workspace close asks before terminating the hidden Inspector job",
                 card != nil && controller.model.workspaces.contains { $0 === workspace } && right.surface != nil)
    card?.cancel.performClick()
    report.check("canceling workspace close leaves the live Inspector shell in place",
                 workspace.inspectorTerminal === right && right.surface != nil)
    if card != nil {
        controller.showInspectorTab(.terminal)
        let mounted = await inspectorTerminalWait { controller.visibleInspectorTerminal === right }
        // This case starts from the Inspector as keyboard responder. Window tests cover automatic focus.
        let focused = mounted && controller.window.makeFirstResponder(right) &&
            controller.window.firstResponder === right
        report.check("the busy Inspector is the keyboard responder before closing from its workspace", focused)
        controller.requestCloseWorkspaces([workspace])
        report.check("workspace close moves keyboard focus to its confirmation card host",
                     controller.window.firstResponder === central && pane.view.overlay.card != nil)
        await type("\u{1b}", window: controller.window)
        report.check("Escape cancels the card and returns focus to the Inspector job",
                     pane.view.overlay.card == nil && workspace.inspectorTerminal === right &&
                     controller.window.firstResponder === right)
        let originalInput = central.onUserInput
        var centralInputs = 0
        central.onUserInput = {
            centralInputs += 1
            originalInput?()
        }
        controller.requestCloseWorkspaces([workspace])
        report.check("a new workspace close card is ready for keyboard cancellation",
                     pane.view.overlay.card != nil && controller.window.firstResponder === central)
        await type("x", window: controller.window)
        report.check("a typing key cancels the card without reaching the central shell",
                     centralInputs == 0 && pane.view.overlay.card == nil &&
                     controller.window.firstResponder === right)
        central.onUserInput = originalInput
    }
    let busyGroup = right.foregroundPID
    if workspace.inspectorTerminal === right {
        do {
            let original = try String(contentsOf: config, encoding: .utf8)
            try (original + "\nconfirm-close-surface = false\n").write(to: config, atomically: true, encoding: .utf8)
            controller.reloadTerminalConfig()
            let declined = await inspectorTerminalWait { !right.needsConfirmQuit }
            report.check("quit follows Ghostty's explicit no-confirmation setting for Inspector surfaces",
                         declined && controller.quitConfirmationWorkspaceTitles.count == controller.panesNeedingQuitConfirmation.count)
            report.check("the Inspector still identifies a live foreground job for explicit Close",
                         declined && controller.inspectorTerminalRunningProcess(right) != nil)
        } catch {
            report.check("configured the isolated Ghostty confirmation opt-out", false, error.localizedDescription)
        }
    }
    controller.requestCloseWorkspaces([workspace])
    pane.view.overlay.card?.confirm.performClick()
    let stopped = await inspectorTerminalWait { !ClaudeProcess.groupAlive(busyGroup) }
    report.check("confirmed workspace close terminates the Inspector foreground job",
                 nested && stopped && !controller.model.workspaces.contains { $0 === workspace })

    let replacementWorkspace = controller.newWorkspace(program: "/bin/sh")
    controller.openInspectorTerminal(in: replacementWorkspace, command: "/bin/zsh -fi")
    if let replacement = replacementWorkspace.inspectorTerminal,
       let host = replacementWorkspace.focusedPane {
        replacement.sendText("case $- in *i*) printf 'replacement-%s\\n' interactive;; esac\n")
        let interactive = await inspectorTerminalWait {
            replacement.viewportRows().rows.contains { $0.text == "replacement-interactive" } &&
            replacement.foregroundPID > 0 && host.foregroundPID > 0
        }
        let group = replacement.foregroundPID
        let originalPID = ClaudeProcess.representative(ofGroup: group)
        if interactive {
            // Keep zsh from handing the foreground back to login during exec.
            replacement.sendText("unsetopt monitor; exec /bin/zsh -fc 'zmodload zsh/zselect || exit; printf \"replacement-%s\\n\" ready; zselect -t 3000'\n")
        }
        let replaced = interactive ? await inspectorTerminalWait {
            replacement.viewportRows().rows.contains { $0.text == "replacement-ready" }
        } : false
        let sameGroup = group > 0 && replacement.foregroundPID == group && originalPID == group &&
            ClaudeProcess.representative(ofGroup: group) == originalPID
        let name = originalPID.flatMap(ClaudeProcess.name)
        let noChild: Bool
        if case .gone = ClaudeProcess.groupStatus(group, childOf: group) { noChild = true }
        else { noChild = false }
        let confirmationDisabled = !replacement.needsConfirmQuit
        let fixtureReady = replaced && sameGroup && noChild && confirmationDisabled
        report.check("a noninteractive shell replaced the Inspector prompt in place without a child job", fixtureReady,
                     "replacement output=\(replaced), group=\(group), foreground=\(replacement.foregroundPID), " +
                     "pid=\(originalPID ?? -1), name=\(name ?? "unknown"), no child=\(noChild), " +
                     "confirmation disabled=\(confirmationDisabled)" + (fixtureReady ? "" : "\n" + replacement.readText(viewportOnly: true)))
        let process = controller.inspectorTerminalRunningProcess(replacement)
        report.check("explicit Close detects the live replacement even when Ghostty confirmation is disabled",
                     fixtureReady && process != nil && process == name, process ?? "no process")
        controller.requestCloseWorkspaces([replacementWorkspace])
        report.check("workspace close asks before terminating the replacement shell",
                     replaced && controller.runningProcess(host) == nil && host.view.overlay.card != nil &&
                     replacementWorkspace.inspectorTerminal === replacement && replacement.surface != nil)
        host.view.overlay.card?.confirm.performClick()
    } else {
        report.check("created the workspace and Inspector for the replacement case", false)
    }

    let workspaceToQuit = controller.newWorkspace()
    controller.showInspectorTab(.preview)
    controller.openInspectorTerminal(in: workspaceToQuit, command: "/bin/sh")
    if let hidden = workspaceToQuit.inspectorTerminal {
        let readyToQuit = await inspectorTerminalWait { hidden.foregroundPID > 0 }
        let shell = hidden.foregroundPID
        hidden.sendText("/bin/sleep 30\n")
        let working = readyToQuit ? await inspectorTerminalWait {
            hidden.foregroundPID > 0 && hidden.foregroundPID != shell
        } : false
        let job = hidden.foregroundPID
        controller.shutdown()
        let gone = await inspectorTerminalWait { !ClaudeProcess.groupAlive(job) }
        report.check("shutdown frees a hidden Inspector surface and terminates its foreground job",
                     working && gone && hidden.surface == nil && workspaceToQuit.inspectorTerminal == nil)
    } else {
        report.check("created the hidden Inspector for shutdown", false)
    }
    return finish(report, controller)
}
