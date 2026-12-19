import AppKit
@testable import LmuxUI

@MainActor
func runInspectorTerminal(_ name: String?) async -> Int32 {
    let cases = ["reflow", "ownership", "directory", "launch", "workspace", "lifecycle", "collapse", "launch-focus", "shortcut-toggle", "cli-control", "preview",
                 "last-tab", "window", "close-confirmation", "cmux"]
    guard let name, cases.contains(name) else {
        print("FAIL [inspector-terminal] select one case: \(cases.joined(separator: ", ")); use App/scripts/apptest.sh --inspector-terminal for all cases")
        return 2
    }
    let report = Report()
    report.section = "inspector-terminal/\(name)"
    switch name {
    case "directory": return await runInspectorTerminalDirectory(report)
    case "collapse": return await runInspectorTerminalCollapse()
    case "launch-focus": return await runInspectorTerminalLaunchFocus()
    case "shortcut-toggle": return await runInspectorTerminalShortcutToggle()
    case "cli-control": return await runInspectorTerminalCLIControl()
    case "last-tab": return await runInspectorTerminalLastTab()
    case "window": return await runInspectorTerminalWindow()
    case "close-confirmation": return await runInspectorTerminalCloseConfirmation()
    default: break
    }
    let controller = makeController()
    switch name {
    case "cmux":
        let home = paths.stateDir.appendingPathComponent("cmux-home", isDirectory: true)
        _ = writeCmuxFixture(home)
        checkCmuxInspectorTerminals(report, controller, CmuxImport.plan(CmuxSources(home: home)))
        return finish(report, controller)
    case "launch":
        await runInspectorTerminalLaunch(controller, report)
        return finish(report, controller)
    case "workspace":
        await runInspectorTerminalWorkspace(controller, report)
        return finish(report, controller)
    case "lifecycle":
        await runInspectorTerminalLifecycle(controller, report)
        return finish(report, controller)
    default:
        break
    }
    if name == "ownership" {
        guard let first = controller.model.selected else {
            report.check("workspace exists", false)
            return finish(report, controller)
        }
        let second = controller.newWorkspace(select: false)
        controller.openInspectorTerminal(in: first, command: "/bin/sh")
        let original = first.inspectorTerminal
        controller.openInspectorTerminal(in: first, command: "/bin/sh")
        controller.showInspectorTab(.terminal)
        controller.select(second)
        report.check("a newly selected workspace has no Inspector shell", second.inspectorTerminal == nil)
        controller.openInspectorTerminal(in: second, command: "/bin/sh")
        report.check("owned shell is reused", original != nil && original === first.inspectorTerminal)
        report.check("workspaces have separate surfaces",
                     second.inspectorTerminal != nil && second.inspectorTerminal !== original)
        report.check("central panes are unaffected", first.panes.count == 1 && second.panes.count == 1)
        controller.select(first)
        controller.root.layoutSubtreeIfNeeded()
        let remounted = await inspectorTerminalWait {
            controller.visibleInspectorTerminal != nil && controller.visibleInspectorTerminal === original
        }
        report.check("returning to the first workspace remounts its original shell", remounted)
        if let original {
            controller.window.makeFirstResponder(original)
            await cmd("w", option: true, window: controller.window)
        }
        report.check("⌥⌘W from the Inspector leaves both central workspaces in place",
                     controller.model.workspaces.contains { $0 === first } &&
                     controller.model.workspaces.contains { $0 === second } && first.panes.count == 1)
        report.check("explicit close frees the first surface", original?.surface == nil && first.inspectorTerminal == nil)
        report.check("closing one shell preserves the other", second.inspectorTerminal?.surface != nil)
        controller.openInspectorTerminal(in: first, command: "/bin/sh")
        report.check("reopening starts a fresh right-side shell", first.inspectorTerminal != nil && first.inspectorTerminal !== original)
        let replacement = first.inspectorTerminal
        if let original { controller.runtime.onCloseSurface?(original, false) }
        report.check("a stale exit cannot close its replacement", replacement != nil && first.inspectorTerminal === replacement)
        if let background = second.inspectorTerminal { controller.runtime.onCloseSurface?(background, false) }
        report.check("an inactive shell exit only affects its workspace",
                     second.inspectorTerminal == nil && first.inspectorTerminal === replacement)
        return finish(report, controller)
    }
    return await runInspectorTerminalReflow(controller, report, preview: name == "preview")
}

@MainActor
func inspectorTerminalWait(_ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(6)
    while !condition() {
        if ContinuousClock.now >= deadline { return false }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return true
}
