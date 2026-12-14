// @feature: session-command-dock.feature
// @scenario: 暗色中央終端機顯示有材質層次的三圖示膠囊
// @scenario: 減少透明度與縮窄視窗仍可操作
import AppKit
import SwiftUI
import LmuxTokens
import LmuxTranscript
@testable import LmuxUI

private typealias T = LmuxTokens

@MainActor
func runSessionCommandDockLayout() async -> Int32 {
    let report = Report()
    report.section = "session-command-dock/layout"
    let controller = makeSessionCommandDockController()

    guard let pane = controller.model.selected?.focusedPane else {
        report.check("initial pane exists", false)
        return finish(report, controller)
    }
    _ = await sinks.waitReady(pane.id)

    // 1. Dark mode uses 5pt outer canvas margin, Light mode uses T.Layout.paneGap (8pt).
    controller.setAppearance(.dark)
    controller.root.layoutSubtreeIfNeeded()
    let dock = controller.root.content.commandDockView
    let content = controller.root.content
    let paneFrameDark = content.paneFrame
    report.check("dark canvas uses 5pt symmetric inset",
                 abs(paneFrameDark.minX - 5) <= 0.5
                 && abs(paneFrameDark.minY - 5) <= 0.5
                 && abs((content.bounds.maxY - paneFrameDark.maxY) - 5) <= 0.5,
                 "paneFrame=\(paneFrameDark) content=\(content.bounds)")
    report.check("dock is visible on terminal tab", !dock.isHidden)
    report.check("dock is horizontally centered in content canvas",
                 abs(dock.frame.midX - content.bounds.midX) <= 1.5,
                 "dock=\(dock.frame) content=\(content.bounds)")
    report.check("dock floats over bottom of terminal pane frame",
                 dock.frame.minY >= paneFrameDark.minY
                 && dock.frame.maxY <= paneFrameDark.maxY - 0.5,
                 "dock=\(dock.frame) paneFrame=\(paneFrameDark)")
    report.check("content canvas stays above Footer",
                 content.frame.maxY <= controller.root.footerHost.frame.minY + 0.5,
                 "content=\(content.frame) footer=\(controller.root.footerHost.frame)")

    controller.setAppearance(.light)
    controller.root.layoutSubtreeIfNeeded()
    let paneFrameLight = content.paneFrame
    report.check("light canvas preserves paneGap (8pt)",
                 abs(paneFrameLight.minX - LmuxTokens.Layout.paneGap) <= 0.5,
                 "paneFrameLight=\(paneFrameLight)")
    controller.setAppearance(.dark)
    controller.root.layoutSubtreeIfNeeded()

    // 2. Narrow window + reduced height preserves non-overlapping layout.
    controller.window.setFrame(NSRect(x: 0, y: 0, width: 520, height: 340), display: false)
    controller.root.layoutSubtreeIfNeeded()
    let narrowPane = content.paneFrame
    report.check("narrow/short window keeps dock floating over terminal pane and above footer",
                 !dock.isHidden
                 && dock.frame.minY >= narrowPane.minY
                 && dock.frame.maxY <= narrowPane.maxY - 0.5
                 && content.frame.maxY <= controller.root.footerHost.frame.minY + 0.5
                 && narrowPane.height >= 40,
                 "narrowPane=\(narrowPane) dock=\(dock.frame)")
    controller.window.setFrame(NSRect(x: 0, y: 0, width: 1280, height: 800), display: false)
    controller.root.layoutSubtreeIfNeeded()

    // 3. Preview tab hides dock; returning to terminal tab restores dock.
    let mdURL = paths.stateDir.appendingPathComponent("layout-note.md")
    try? Data("# Layout\n".utf8).write(to: mdURL)
    let previewTab = controller.newPreviewTab(mdURL, after: pane)
    controller.root.layoutSubtreeIfNeeded()
    report.check("preview tab hides command dock", previewTab != nil && dock.isHidden)
    controller.selectTab(pane)
    controller.root.layoutSubtreeIfNeeded()
    report.check("switching back to terminal tab shows command dock", !dock.isHidden)

    // 4. Split, zoom, workspace switch, and Inspector collapse keep dock mounted above Footer.
    let splitPane = controller.split(pane, .right)
    if let splitPane { _ = await sinks.waitReady(splitPane.id) }
    controller.root.layoutSubtreeIfNeeded()
    report.check("dock stays visible and floating inside pane after split",
                 !dock.isHidden
                 && dock.frame.minY >= content.paneFrame.minY
                 && dock.frame.maxY <= content.paneFrame.maxY - 0.5)

    controller.menuToggleSplitZoom(nil)
    controller.root.layoutSubtreeIfNeeded()
    report.check("dock stays visible after split zoom",
                 !dock.isHidden
                 && dock.frame.minY >= content.paneFrame.minY
                 && dock.frame.maxY <= content.paneFrame.maxY - 0.5)
    controller.menuToggleSplitZoom(nil)

    let ws1 = controller.model.selected
    let ws2 = controller.newWorkspace()
    if let p2 = ws2.focusedPane { _ = await sinks.waitReady(p2.id) }
    controller.root.layoutSubtreeIfNeeded()
    report.check("dock stays visible after workspace switch", !dock.isHidden)
    if let ws1 { controller.select(ws1) }
    controller.toggleInspector()
    controller.root.layoutSubtreeIfNeeded()
    report.check("dock stays visible and centered after Inspector toggle",
                 !dock.isHidden && abs(dock.frame.midX - content.bounds.midX) <= 1.5)

    // 5. Injected button actions fire on click in exact order (command, terminal, documents).
    var hits: [String] = []
    controller.commandDockActions = SessionCommandDockActions(
        onCommand: { hits.append("command") },
        onTerminal: { hits.append("terminal") },
        onDocuments: { hits.append("documents") }
    )
    for btn in [dock.commandButton, dock.terminalButton, dock.documentsButton] {
        await click(btn, at: NSPoint(x: btn.bounds.midX, y: btn.bounds.midY))
    }
    report.check("three dock buttons hit in order command -> terminal -> documents",
                 hits == ["command", "terminal", "documents"],
                 "hits=\(hits)")

    return finish(report, controller)
}

@MainActor
func runSessionCommandDockAccessibility() async -> Int32 {
    let report = Report()
    report.section = "session-command-dock/accessibility"
    let controller = makeSessionCommandDockController()

    guard let pane = controller.model.selected?.focusedPane else {
        report.check("initial pane exists", false)
        return finish(report, controller)
    }
    _ = await sinks.waitReady(pane.id)
    controller.root.layoutSubtreeIfNeeded()

    let dock = controller.root.content.commandDockView
    let buttons = [dock.commandButton, dock.terminalButton, dock.documentsButton]
    report.check("dock buttons ordered command < terminal < documents by minX",
                 buttons[0].frame.minX < buttons[1].frame.minX && buttons[1].frame.minX < buttons[2].frame.minX)
    report.check("all buttons have non-empty accessibilityLabel and toolTip",
                 buttons.allSatisfy {
                     !($0.accessibilityLabel() ?? "").isEmpty && !($0.toolTip ?? "").isEmpty
                 })

    // Badge dot & VoiceOver value update when candidates are present.
    report.check("command button starts without badge dot", !dock.commandButton.showsBadgeDot)
    _ = sendHook(pane: pane.id, hook("SessionStart", session: "sess-a11y", "\"source\":\"startup\""))
    _ = await waitFor { pane.claudeSessionID == "sess-a11y" }
    let key = SessionCommandSourceKey(paneID: pane.id, sessionID: "sess-a11y", transcriptPath: "/tmp/a.jsonl", generation: pane.commandHandoffs.generation)
    pane.commandHandoffs.items = [
        SessionCommandItem(
            id: "a11y-1",
            handoff: CommandHandoff(command: "pwd", sourceText: "pwd", kind: .marked),
            source: key,
            turnUUID: "u1",
            turnIndex: 1,
            turnGeneration: 0,
            replyVersion: "v1"
        )
    ]
    let badgeUpdated = await waitFor { dock.commandButton.showsBadgeDot }
    let valueStr = (dock.commandButton.accessibilityValue() as? String) ?? ""
    report.check("badge dot shown and accessibilityValue updated when candidates exist",
                 badgeUpdated && !valueStr.isEmpty && valueStr != "無待確認指令",
                 "value=\(valueStr)")

    // Reduce Transparency fallback check.
    dock.forceOpaqueForTests = true
    report.check("dock switches to opaque fallback when Reduce Transparency is enabled", dock.isOpaqueFallback)
    dock.forceOpaqueForTests = false

    return finish(report, controller)
}

@MainActor
private func sendKey(code: UInt16, chars: String, mods: NSEvent.ModifierFlags = [], window: NSWindow) async {
    let ts = ProcessInfo.processInfo.systemUptime
    for t in [NSEvent.EventType.keyDown, .keyUp] {
        let e = NSEvent.keyEvent(
            with: t,
            location: .zero,
            modifierFlags: mods,
            timestamp: ts,
            windowNumber: window.windowNumber,
            context: nil,
            characters: chars,
            charactersIgnoringModifiers: chars,
            isARepeat: false,
            keyCode: code
        )!
        dispatchKey(e, window: window)
    }
    await sleepMs(60)
}

@MainActor
func runSessionCommandDockFocus() async -> Int32 {
    let report = Report()
    report.section = "session-command-dock/dock-focus"
    let controller = makeSessionCommandDockController()

    guard let pane = controller.model.selected?.focusedPane,
          let surface = pane.surface else {
        report.check("initial terminal pane exists", false)
        return finish(report, controller)
    }
    _ = await sinks.waitReady(pane.id)
    controller.buildMainMenu()
    controller.root.layoutSubtreeIfNeeded()
    controller.ensureFocus()
    report.check("terminal SurfaceView starts as firstResponder", controller.window.firstResponder === surface)

    // 1. Discoverable Window menu action exists and invokes dock focus.
    let windowMenu = NSApp.mainMenu?.items.compactMap(\.submenu).first { $0.title == "Window" }
    let focusItem = windowMenu?.items.first { $0.identifier?.rawValue == "focusCommandDock" }
    report.check("Window menu exposes focusCommandDock action",
                 focusItem != nil && focusItem?.action == #selector(LmuxController.menuFocusCommandDock(_:)))

    // 2. Normal Tab in terminal goes to PTY and does NOT jump into the dock.
    let sinkLogBeforeTab = sinks.bytes(pane.id).count
    await sendKey(code: 48, chars: "\t", window: controller.window)
    _ = await waitFor(2) { sinks.bytes(pane.id).count > sinkLogBeforeTab }
    report.check("normal Tab in terminal reaches PTY and keeps terminal focus",
                 sinks.bytes(pane.id).count > sinkLogBeforeTab && controller.window.firstResponder === surface)

    // 3. Invoke menu action -> firstResponder enters dock; ensureFocus() preserves it; 0 PTY bytes written.
    let sinkCountBeforeDock = sinks.bytes(pane.id).count
    if let focusItem, let sel = focusItem.action {
        NSApp.sendAction(sel, to: focusItem.target, from: focusItem)
    }
    await sleepMs(50)
    let dock = controller.root.content.commandDockView
    report.check("focusCommandDock moves firstResponder to commandButton",
                 controller.window.firstResponder === dock.commandButton)
    controller.ensureFocus()
    report.check("ensureFocus preserves focus while on visible dock",
                 controller.window.firstResponder === dock.commandButton)

    // 4. Tab and Arrow keys navigate across the 3 dock buttons without sending to PTY.
    await sendKey(code: 48, chars: "\t", window: controller.window)
    report.check("Tab advances from commandButton to terminalButton",
                 controller.window.firstResponder === dock.terminalButton)
    await sendKey(code: 48, chars: "\t", window: controller.window)
    report.check("Tab advances from terminalButton to documentsButton",
                 controller.window.firstResponder === dock.documentsButton)
    await sendKey(code: 48, chars: "\t", mods: .shift, window: controller.window)
    report.check("Shift-Tab moves back to terminalButton",
                 controller.window.firstResponder === dock.terminalButton)

    // 5. Space activates focused dock button via injected actions.
    var activated: [String] = []
    controller.commandDockActions = SessionCommandDockActions(
        onCommand: { activated.append("command") },
        onTerminal: { activated.append("terminal") },
        onDocuments: { activated.append("documents") }
    )
    await sendKey(code: 49, chars: " ", window: controller.window)
    report.check("Space activates focused terminalButton", activated == ["terminal"], "activated=\(activated)")

    // 6. Escape returns focus to source terminal without sending PTY bytes.
    await sendKey(code: 53, chars: "\u{1b}", window: controller.window)
    report.check("Escape returns firstResponder to source terminal SurfaceView",
                 controller.window.firstResponder === surface)
    report.check("dock navigation and Escape wrote 0 bytes to PTY",
                 sinks.bytes(pane.id).count == sinkCountBeforeDock)

    return finish(report, controller)
}

@MainActor
private func findFooterButton(in root: AnyObject, labelContains needle: String) -> AnyObject? {
    let label = (root.accessibilityLabel?() ?? "") + " " + (root.accessibilityTitle?() ?? "")
    if (root is NSAccessibilityButton || root.accessibilityRole?() == .button) && label.contains(needle) {
        return root
    }
    let children = root.accessibilityChildren?() ?? []
    for child in children {
        if let hit = findFooterButton(in: child as AnyObject, labelContains: needle) {
            return hit
        }
    }
    return nil
}

@MainActor
func runSessionCommandDockCanvasMaterial() async -> Int32 {
    let report = Report()
    report.section = "session-command-dock/canvas-material"
    let controller = makeSessionCommandDockController()

    guard let pane = controller.model.selected?.focusedPane else {
        report.check("initial pane exists", false)
        return finish(report, controller)
    }
    _ = await sinks.waitReady(pane.id)

    let content = controller.root.content
    let dock = content.commandDockView

    // 1. Dark appearance: single GlassBackdropView on canvas, 5pt inset, top specular on pane view.
    content.canvasBackdrop.forceOpaque = false
    dock.backdrop.forceOpaque = false
    controller.setAppearance(.dark)
    controller.root.layoutSubtreeIfNeeded()
    let canvasBackdrop = content.canvasBackdrop
    let darkPaneFrame = content.paneFrame
    let topSpec = pane.view.topHighlight
    report.check("dark mode canvas inset is 5pt with single pass-through GlassBackdropView",
                 abs(darkPaneFrame.minX - 5) <= 0.5
                 && canvasBackdrop.superview === content
                 && canvasBackdrop.hitTest(NSPoint(x: content.bounds.midX, y: content.bounds.midY)) == nil)
    report.check("canvas backdrop renders translucent material when not resizing",
                 !canvasBackdrop.isOpaqueFallback && !canvasBackdrop.material.isHidden)
    report.check("pane card shows 1pt top specular highlight matching width",
                 topSpec.superview === pane.view
                 && abs(topSpec.frame.height - 1) <= 0.5
                 && abs(topSpec.frame.width - pane.view.bounds.width) <= 0.5,
                 "topSpec=\(topSpec.frame) pane=\(pane.view.bounds)")

    // 2. Drag resize degrades canvas backdrop & dock backdrop, then restores cleanly.
    controller.root.setAllBackdropsResizing(true)
    report.check("drag resize degrades canvas and dock backdrops to opaque fallback",
                 canvasBackdrop.isResizing && canvasBackdrop.isOpaqueFallback && dock.isResizing && dock.isOpaqueFallback)
    controller.root.setAllBackdropsResizing(false)
    report.check("ending drag resize restores canvas and dock materials",
                 !canvasBackdrop.isResizing && !canvasBackdrop.isOpaqueFallback && !dock.isResizing && !dock.isOpaqueFallback)

    // 3. Light mode baseline preserves 8pt inset and light palette tokens.
    controller.setAppearance(.light)
    controller.root.layoutSubtreeIfNeeded()
    let lightPaneFrame = content.paneFrame
    let canvasAppearance = canvasBackdrop.effectiveAppearance
    canvasAppearance.performAsCurrentDrawingAppearance {
        let canvasRed = canvasBackdrop.translucentTint.nsColor.usingColorSpace(.sRGB)?.redComponent ?? 0
        report.check("light mode preserves 8pt paneGap and light canvas token",
                     canvasAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
                     && abs(lightPaneFrame.minX - T.Layout.paneGap) <= 0.5 && canvasRed > 0.8,
                     "appearance=\(canvasAppearance.name.rawValue) paneGap=\(lightPaneFrame.minX) red=\(canvasRed)")
    }

    // 4. Dark + Reduce Transparency + Narrow window: opaque solid fills, live typing, and Footer control work.
    controller.setAppearance(.dark)
    canvasBackdrop.forceOpaque = true
    dock.forceOpaqueForTests = true
    controller.window.setFrame(NSRect(x: 0, y: 0, width: 520, height: 340), display: false)
    controller.root.layoutSubtreeIfNeeded()
    controller.ensureFocus()

    let narrowUsableHeight = content.paneFrame.height
    report.check("narrow + Reduce Transparency keeps opaque fallbacks and usable terminal height",
                 canvasBackdrop.isOpaqueFallback && dock.isOpaqueFallback && narrowUsableHeight >= 150,
                 "height=\(narrowUsableHeight)")

    await type("echo matok\r", window: controller.window)
    let typed = await sinks.wait(pane.id, contains: "echo matok")
    report.check("terminal still receives real typing under narrow Reduce Transparency", typed)

    // Trigger an existing Footer control ("切換右側欄 (⌥⌘B)") via exact accessibility coordinates.
    controller.model.inspectorVisible = false
    await sleepMs(50)
    let footerHost = controller.root.footerHost
    footerHost.layoutSubtreeIfNeeded()
    let footerToggle = findFooterButton(in: footerHost, labelContains: "切換右側欄")
    if let btn = footerToggle,
       let rect = (btn as? NSAccessibilityElementProtocol)?.accessibilityFrame(),
       rect.width > 0 && rect.height > 0 {
        let winPt = controller.window.convertPoint(fromScreen: NSPoint(x: rect.midX, y: rect.midY))
        let local = footerHost.convert(winPt, from: nil)
        await click(footerHost, at: local)
    } else if let axBtn = footerToggle as? NSAccessibilityButton {
        _ = axBtn.accessibilityPerformPress()
    } else {
        let fb = footerHost.bounds
        await click(footerHost, at: NSPoint(x: fb.width - 26, y: fb.midY))
    }
    _ = await waitFor(2) { controller.model.inspectorVisible }
    report.check("existing Footer control remains clickable and toggles Inspector",
                 controller.model.inspectorVisible,
                 "visible=\(controller.model.inspectorVisible) tab=\(controller.model.inspectorTab)")

    return finish(report, controller)
}

@MainActor
func runSessionCommandDockChromeMaterial() async -> Int32 {
    let report = Report()
    report.section = "session-command-dock/chrome-material"
    let controller = makeSessionCommandDockController()

    guard let pane = controller.model.selected?.focusedPane else {
        report.check("initial pane exists", false)
        return finish(report, controller)
    }
    _ = await sinks.waitReady(pane.id)

    controller.setAppearance(.dark)
    controller.showInspectorTab(.documents)
    controller.root.layoutSubtreeIfNeeded()

    // 1. Existing chrome backdrops keep single-layer NSVisualEffectView architecture (ADR-0003).
    let backdrops: [GlassBackdropView] = [
        controller.root.titlebarBackdrop,
        controller.root.sidebarBackdrop,
        controller.root.rightInspectorBackdrop,
        controller.root.footerBackdrop,
        controller.root.content.canvasBackdrop,
        controller.root.content.commandDockView.backdrop,
    ]
    let totalVisualEffectViews = descendants(NSVisualEffectView.self, in: controller.root).count
    report.check("no extra NSVisualEffectView layers added on chrome controls",
                 totalVisualEffectViews == backdrops.count,
                 "effectViews=\(totalVisualEffectViews) backdrops=\(backdrops.count)")

    // 2. Dark chrome shared tokens: Titlebar chip & Inspector/Sidebar selection use distinct dark tint + top rim.
    let chipFill = TitlebarCenterChip.pillFillColor
    let chipStroke = TitlebarCenterChip.pillHighlightColor
    let titleTint = T.Colors.titlebarBackground.cgColor(dark: true)
    let inspectorTabFill = RightInspectorView<AnyView, AnyView, AnyView, AnyView>.tabPillFillColor(selected: true)
    report.check("TitlebarCenterChip exposes dark liquid glass pill fill and specular highlight tokens",
                 chipFill == T.Colors.chromeChipFill && chipStroke == T.Colors.chromeChipHighlight)
    report.check("Inspector tab selected pill uses distinct chrome fill token and dark titlebar is tinted",
                 inspectorTabFill == T.Colors.chromeChipFill && titleTint.alpha > 0.45 && titleTint.alpha < 0.85,
                 "alpha=\(titleTint.alpha)")

    // 3. Light / Dark switching and drag/opaque fallback behave cleanly across all chrome backdrops.
    controller.setAppearance(.light)
    controller.root.layoutSubtreeIfNeeded()
    let chromeAppearance = controller.root.effectiveAppearance
    chromeAppearance.performAsCurrentDrawingAppearance {
        let titleRed = T.Colors.titlebarBackground.nsColor.usingColorSpace(.sRGB)?.redComponent ?? 0
        let selectionRed = T.Colors.glassCardSelected.nsColor.usingColorSpace(.sRGB)?.redComponent ?? 0
        report.check("light mode keeps bright titlebar and selection pill tokens",
                     chromeAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
                     && titleRed > 0.9 && selectionRed > 0.9,
                     "appearance=\(chromeAppearance.name.rawValue) titleRed=\(titleRed) selectionRed=\(selectionRed)")
    }

    controller.setAppearance(.dark)
    controller.root.setAllBackdropsResizing(true)
    report.check("drag resize degrades all chrome and canvas backdrops simultaneously",
                 backdrops.allSatisfy { $0.isResizing && $0.isOpaqueFallback })
    controller.root.setAllBackdropsResizing(false)
    controller.root.titlebarBackdrop.forceOpaque = true
    controller.root.rightInspectorBackdrop.forceOpaque = true
    report.check("opaque fallback hides NSVisualEffectView material cleanly",
                 controller.root.titlebarBackdrop.isOpaqueFallback
                 && controller.root.titlebarBackdrop.material.isHidden
                 && controller.root.rightInspectorBackdrop.isOpaqueFallback)

    return finish(report, controller)
}
