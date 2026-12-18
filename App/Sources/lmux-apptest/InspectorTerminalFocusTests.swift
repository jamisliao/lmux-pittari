// @feature: inspector-terminal.feature

import AppKit
import GhosttyKit
import LmuxTerminal
@testable import LmuxUI

// @scenario: 由右側終端機收合後，鍵盤回到中央且右側指令繼續執行
@MainActor
func runInspectorTerminalCollapse() async -> Int32 {
    let report = Report()
    report.section = "inspector-terminal/collapse"
    let controller = makeController()
    let window = controller.window!
    controller.model.sidebarVisible = true
    controller.model.sidebarWidth = 260
    guard let workspace = controller.model.selected,
          let defaultPane = workspace.focusedPane,
          let activePane = controller.split(defaultPane, .down),
          let central = activePane.surface else {
        report.check("created two central terminals", false)
        return finish(report, controller)
    }
    let defaultReady = await sinks.waitReady(defaultPane.id)
    let activeReady = await sinks.waitReady(activePane.id)
    report.check("both central PTYs are ready", defaultReady && activeReady)

    controller.focus(defaultPane)
    await click(central, at: NSPoint(x: central.bounds.midX, y: central.bounds.midY))
    report.check("selected the other central terminal before opening Inspector",
                 workspace.focusedPane === activePane && window.firstResponder === central)
    controller.showInspectorTab(.preview)
    await clickInspectorTerminalTab(controller)
    guard await clickInspectorTerminalButton("開啟終端機", in: controller),
          let right = workspace.inspectorTerminal else {
        report.check("opened the Inspector shell from its button", false)
        return finish(report, controller)
    }
    let focused = await waitFor {
        controller.visibleInspectorTerminal === right && window.firstResponder === right && right.foregroundPID > 0
    }
    report.check("the mounted Inspector terminal has keyboard focus", focused)
    let width = central.frame.width
    let inspectorWidth = controller.root.rightInspectorHost.frame.width
    report.check("the central terminal is laid out beside the Inspector",
                 width > 0 && inspectorWidth > 0 && !controller.root.rightInspectorHost.isHidden)

    let fixture = FileManager.default.temporaryDirectory.appendingPathComponent("inspector-focus-" + UUID().uuidString)
    do { try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: false) }
    catch {
        report.check("created shell handshake directory", false, "\(error)")
        return finish(report, controller)
    }
    defer { try? FileManager.default.removeItem(at: fixture) }
    let collapse = InspectorOutputHandshake(directory: fixture, label: "collapse")
    let beforeCollapse = await collapse.start(in: right)
    report.check("right shell printed before collapse and is waiting for release", beforeCollapse)

    await cmd("b", option: true, window: window)
    let collapsed = await waitFor {
        controller.root.rightInspectorHost.isHidden && !right.occlusionVisible
            && abs(central.frame.width - width - inspectorWidth) < 1
    }
    report.check("⌥⌘B returns actual window width to the central terminal", collapsed,
                 "before \(width) pt, after \(central.frame.width) pt, Inspector \(inspectorWidth) pt")
    report.check("focus returns to the central terminal selected before launch",
                 window.firstResponder === central && workspace.focusedPane === activePane)
    await type("aftercollapse\r", window: window)
    let received = await sinks.wait(activePane.id, contains: "aftercollapse")
    report.check("window key events reach the selected central PTY", received && !sinks.text(defaultPane.id).contains("aftercollapse"))

    let completedWhileCollapsed = collapsed ? await collapse.releaseAndWait() : false
    report.check("right shell acknowledges completion while the Inspector is collapsed",
                 completedWhileCollapsed && controller.root.rightInspectorHost.isHidden)
    await cmd("b", option: true, window: window)
    let reopened = await waitFor {
        controller.model.inspectorTab == .terminal && controller.visibleInspectorTerminal === right
            && window.firstResponder === right && collapse.hasOutput(in: right)
    }
    report.check("second ⌥⌘B restores the Terminal tab, focuses it, and shows both output markers", reopened)

    // Resize the actual window with the right terminal focused and a second command awaiting release.
    report.check("right terminal owns focus before resizing", window.firstResponder === right)
    let narrow = InspectorOutputHandshake(directory: fixture, label: "narrow")
    let beforeNarrow = await narrow.start(in: right)
    report.check("right shell is waiting before the window narrows", beforeNarrow)
    let frame = window.frame
    // 619 pt leaves 239 pt for the Inspector, just below its 240 pt minimum.
    window.setFrame(NSRect(x: frame.minX, y: frame.minY, width: 619, height: frame.height), display: false)
    controller.root.layoutSubtreeIfNeeded()
    let autoHidden = await waitFor {
        controller.root.rightInspectorHost.isHidden && !right.occlusionVisible && window.firstResponder === central
    }
    report.check("the narrow window moves keyboard focus back to the central terminal", autoHidden)
    let completedWhileNarrow = autoHidden ? await narrow.releaseAndWait() : false
    report.check("right shell acknowledges completion while hidden at narrow width",
                 completedWhileNarrow && controller.root.rightInspectorHost.isHidden)
    controller.menuOpenInspectorTerminal(nil)
    report.check("the Inspector shortcut leaves keyboard focus in the central terminal at narrow width",
                 controller.root.rightInspectorHost.isHidden && window.firstResponder === central)
    window.setFrame(frame, display: false)
    controller.root.layoutSubtreeIfNeeded()
    let widened = await waitFor { controller.visibleInspectorTerminal === right && narrow.hasOutput(in: right) }
    report.check("widening restores the same shell and its new output", widened)
    report.check("widening after the rejected shortcut leaves the keyboard in the central terminal",
                 widened && window.firstResponder === central)
    return finish(report, controller)
}

// @scenario: 從目前中央終端機的工作目錄開啟右側 shell
@MainActor
func runInspectorTerminalLaunchFocus() async -> Int32 {
    let report = Report()
    report.section = "inspector-terminal/launch-focus"
    let controller = makeController(openingDirectories: ["/"])
    let window = controller.window!
    guard let workspace = controller.model.selected,
          let pane = workspace.focusedPane, let central = pane.surface,
          let token = controller.token(for: pane) else {
        report.check("created a central terminal with a pane token", false)
        return finish(report, controller)
    }
    let ready = await sinks.waitReady(pane.id)
    report.check("the central PTY is ready", ready)
    controller.showInspectorTab(.preview)
    await clickInspectorTerminalTab(controller)
    let opened = await clickInspectorTerminalButton("開啟終端機", in: controller, settleMs: 16)
    // The launch button should give the terminal focus. Send keys without waiting for firstResponder.
    await type("pwd\r", window: window)
    guard opened, let right = workspace.inspectorTerminal else {
        report.check("opened the Inspector shell from its button", false)
        return finish(report, controller)
    }
    let pwd = await waitFor { right.viewportRows().rows.contains { $0.text == "/" } }
    let launchInputWorked = pwd && window.firstResponder === right && !sinks.text(pane.id).contains("pwd")
    report.check("keys sent through the window immediately after launch execute in the shell", launchInputWorked,
                 launchInputWorked ? "" : "right output: \(right.readText(viewportOnly: true))")

    let otherWorkspace = controller.newWorkspace(select: false)
    guard let otherPane = otherWorkspace.focusedPane, let otherCentral = otherPane.surface else {
        report.check("created a second workspace", false)
        return finish(report, controller)
    }
    let otherReady = await sinks.waitReady(otherPane.id)
    report.check("the second workspace's central PTY is ready", otherReady)
    // Queue a focus update in the first workspace and switch workspace before AppKit handles it.
    controller.showInspectorTab(.trace)
    controller.showInspectorTab(.terminal)
    controller.root.layoutSubtreeIfNeeded()
    controller.select(otherWorkspace)
    await type("workspacefocus\r", window: window)
    let otherReceived = await sinks.wait(otherPane.id, contains: "workspacefocus")
    report.check("after a rapid tab and workspace switch, window input reaches the new workspace",
                 otherReceived && window.firstResponder === otherCentral && !right.occlusionVisible)

    controller.select(workspace)
    let remounted = await waitFor { controller.visibleInspectorTerminal === right }
    await click(right, at: NSPoint(x: right.bounds.midX, y: right.bounds.midY))
    report.check("the first workspace's Inspector terminal owns focus before Ask", remounted && window.firstResponder === right)
    for selector in [#selector(LmuxController.menuRenameTab(_:)), #selector(LmuxController.menuCloseOtherTabs(_:))] {
        let item = NSMenuItem(title: "", action: selector, keyEquivalent: "")
        report.check("Inspector focus disables \(NSStringFromSelector(selector))", !controller.validateMenuItem(item))
    }
    controller.showInspectorTab(.terminal)
    controller.root.layoutSubtreeIfNeeded()
    func createAsk() -> [String: Any] {
        controller.handleControl(["cmd": "ask-create", "token": token, "lenient": true, "spec": [
            "intro": "Confirm while the Inspector terminal is open.",
            "questions": [["id": "focus", "question": "Keep keyboard focus?", "options": ["Yes"]]]
        ]])
    }
    controller.setAutomaticSecureInput(true, for: right)
    let protectedAsk = createAsk()
    controller.windowShownOverride = false
    controller.syncOcclusion()
    report.check("occluding a key Inspector preserves secure keyboard input while suspending rendering",
                 !right.occlusionVisible && controller.wantsSecureInput && window.firstResponder === right)
    controller.windowShownOverride = nil
    controller.syncOcclusion()
    await type("echo askheld\r", window: window)
    let stayedInInspector = await waitFor { right.viewportRows().rows.contains { $0.text == "askheld" } }
    report.check("Ask remains pending without redirecting input during an Inspector password prompt",
                 protectedAsk["sessionId"] is String && pane.hasPendingAsk &&
                 controller.model.inspectorTab == .terminal && window.firstResponder === right &&
                 stayedInInspector && !sinks.text(pane.id).contains("askheld"))
    controller.setAutomaticSecureInput(false, for: right)
    controller.syncInspectorForFocusedPane()
    report.check("ending protected input leaves Ask pending with the same terminal focused",
                 pane.hasPendingAsk && controller.model.inspectorTab == .terminal && window.firstResponder === right)
    if let protectedID = protectedAsk["sessionId"] as? String {
        let host = controller.root.rightInspectorHost
        controller.root.layoutSubtreeIfNeeded()
        let y = host.isFlipped ? 19 : host.bounds.height - 19
        await click(host, at: NSPoint(x: host.bounds.width / 10, y: y))
        let selectedAsk = await waitFor {
            controller.model.inspectorTab == .ask &&
            controller.askStore.activeSession(for: pane.id)?.id == protectedID && right.window == nil
        }
        report.check("the pending Ask can be opened manually after protected Inspector input", selectedAsk)
        controller.askStore.cancel(sessionID: protectedID)
    }
    controller.syncAskStates()
    let readyForOrdinaryAsk = await waitFor { controller.visibleInspectorTerminal === right }
    if readyForOrdinaryAsk { window.makeFirstResponder(right) }

    controller.assumeAppActive = true
    let created = createAsk()
    guard let sessionID = created["sessionId"] as? String else {
        report.check("opened Ask over the Inspector terminal", false, "\(created)")
        return finish(report, controller)
    }
    await type("echo asknormal\r", window: window)
    let ordinaryInput = await waitFor { right.viewportRows().rows.contains { $0.text == "asknormal" } }
    let entry = controller.model.notifications.first
    report.check("ordinary Inspector input continues while an unread Ask waits for selection",
                 controller.model.inspectorTab == .terminal && window.firstResponder === right &&
                 ordinaryInput && !sinks.text(pane.id).contains("asknormal") &&
                 entry?.paneID == pane.id && entry?.read == false)

    controller.askStore.cancel(sessionID: sessionID)
    controller.syncAskStates()
    let restored = await waitFor {
        controller.model.inspectorTab == .terminal && controller.visibleInspectorTerminal === right
    }
    controller.focus(pane)
    await type("afterask\r", window: window)
    let resumedCentral = await sinks.wait(pane.id, contains: "afterask")
    report.check("resolving Ask restores the same terminal without stealing central focus",
                 restored && resumedCentral && window.firstResponder === central)
    if restored { window.makeFirstResponder(right) }
    var target = ghostty_target_s()
    target.tag = GHOSTTY_TARGET_SURFACE
    var action = ghostty_action_s()
    action.tag = GHOSTTY_ACTION_CLOSE_TAB
    for mode in [GHOSTTY_ACTION_CLOSE_TAB_MODE_OTHER, GHOSTTY_ACTION_CLOSE_TAB_MODE_RIGHT] {
        action.action.close_tab_mode = mode
        guard workspace.inspectorTerminal === right else { break }
        let handled = controller.runtime.actionHandler?(target, action, right)
        report.check("Inspector consumes unsupported close-tab mode without closing its workspace",
                     handled == true && controller.model.selected === workspace && workspace.inspectorTerminal === right &&
                     pane.view.overlay.card == nil)
    }
    return finish(report, controller)
}

@MainActor
func runInspectorTerminalShortcutToggle() async -> Int32 {
    let report = Report()
    report.section = "inspector-terminal/shortcut-toggle"
    let controller = makeController()
    let window = controller.window!
    guard let workspace = controller.model.selected,
          let pane = workspace.focusedPane,
          let central = pane.surface else {
        report.check("initial workspace and central pane exist", false)
        return finish(report, controller)
    }
    let ready = await sinks.waitReady(pane.id)
    report.check("central PTY is ready", ready)

    // Start with Inspector closed on a non-terminal tab and no Inspector terminal launched.
    controller.showInspectorTab(.preview)
    controller.toggleInspector()
    controller.root.layoutSubtreeIfNeeded()
    report.check("Inspector starts closed on .preview without a terminal",
                 !controller.model.inspectorVisible && controller.model.inspectorTab == .preview
                 && workspace.inspectorTerminal == nil && window.firstResponder === central)

    // 1. Pressing ⌥⌘B while closed opens Inspector, launches the terminal, and focuses it.
    await cmd("b", option: true, window: window)
    let launched = await waitFor {
        guard let right = workspace.inspectorTerminal else { return false }
        return controller.model.inspectorVisible
            && controller.model.inspectorTab == .terminal
            && !controller.root.rightInspectorHost.isHidden
            && controller.visibleInspectorTerminal === right
            && window.firstResponder === right
            && right.foregroundPID > 0
    }
    guard let right = workspace.inspectorTerminal else {
        report.check("⌥⌘B opens Inspector, launches terminal, and focuses it", false)
        return finish(report, controller)
    }
    report.check("⌥⌘B opens Inspector, launches terminal, and focuses it", launched)

    await type("echo shortcutopen\r", window: window)
    let typedIntoRight = await waitFor { right.viewportRows().rows.contains { $0.text == "shortcutopen" } }
    report.check("typing after ⌥⌘B reaches the Inspector terminal, not the central pane",
                 typedIntoRight && !sinks.text(pane.id).contains("shortcutopen"))

    // 2. Pressing ⌥⌘B while open on a non-terminal tab directly collapses Inspector and returns focus to central.
    controller.showInspectorTab(.preview)
    controller.root.layoutSubtreeIfNeeded()
    await cmd("b", option: true, window: window)
    let collapsedFromPreview = await waitFor {
        !controller.model.inspectorVisible && controller.root.rightInspectorHost.isHidden
            && window.firstResponder === central
    }
    report.check("⌥⌘B while open on .preview collapses Inspector and restores central focus", collapsedFromPreview)

    // 3. Pressing ⌥⌘B again reopens Inspector on .terminal, reuses the existing shell, and focuses it.
    await cmd("b", option: true, window: window)
    let reopened = await waitFor {
        controller.model.inspectorVisible
            && controller.model.inspectorTab == .terminal
            && workspace.inspectorTerminal === right
            && controller.visibleInspectorTerminal === right
            && window.firstResponder === right
    }
    report.check("reopening via ⌥⌘B reuses the existing Inspector terminal and focuses it", reopened)

    // 4. Direct toggleInspector() (e.g. Titlebar/Footer button) still preserves non-terminal tab.
    controller.showInspectorTab(.preview)
    controller.toggleInspector()
    controller.root.layoutSubtreeIfNeeded()
    controller.toggleInspector()
    controller.root.layoutSubtreeIfNeeded()
    report.check("direct toggleInspector() preserves .preview tab without forcing .terminal",
                 controller.model.inspectorVisible && controller.model.inspectorTab == .preview
                 && window.firstResponder === central)

    return finish(report, controller)
}

private struct InspectorOutputHandshake {
    let directory: URL
    let label: String

    private var release: URL { directory.appendingPathComponent("\(label)-release") }
    private var acknowledged: URL { directory.appendingPathComponent("\(label)-ack") }
    private var before: String { "before-\(label)" }
    private var after: String { "during-\(label)" }

    @MainActor
    func start(in terminal: SurfaceView) async -> Bool {
        terminal.sendText("printf '%s\\n' '\(before)'; while [ ! -f '\(release.path)' ]; do sleep 0.02; done; printf '%s\\n' '\(after)'; : > '\(acknowledged.path)'\n")
        return await waitFor { terminal.viewportRows().rows.contains { $0.text == before } }
    }

    @MainActor
    func releaseAndWait() async -> Bool {
        guard FileManager.default.createFile(atPath: release.path, contents: Data()) else { return false }
        return await waitFor { FileManager.default.fileExists(atPath: acknowledged.path) }
    }

    @MainActor
    func hasOutput(in terminal: SurfaceView) -> Bool {
        let rows = terminal.viewportRows().rows.map(\.text)
        return rows.contains(before) && rows.contains(after)
    }
}
