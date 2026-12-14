import AppKit
import LmuxTokens

private typealias T = LmuxTokens

/// Callbacks triggered by the 3-icon Session Command Dock at the bottom of the central terminal canvas.
@MainActor
public struct SessionCommandDockActions {
    public var onCommand: () -> Void
    public var onTerminal: () -> Void
    public var onDocuments: () -> Void

    public init(
        onCommand: @escaping () -> Void = {},
        onTerminal: @escaping () -> Void = {},
        onDocuments: @escaping () -> Void = {}
    ) {
        self.onCommand = onCommand
        self.onTerminal = onTerminal
        self.onDocuments = onDocuments
    }
}

/// Individual icon pill inside `SessionCommandDockView`.
@MainActor
public final class SessionCommandDockButton: NSView {
    public let symbolName: String
    public var action: (() -> Void)?
    public var onKeyDown: ((NSEvent) -> Bool)?

    public var showsBadgeDot = false {
        didSet {
            if showsBadgeDot != oldValue {
                needsDisplay = true
            }
        }
    }

    public var isPressedState = false {
        didSet {
            if isPressedState != oldValue {
                needsDisplay = true
            }
        }
    }

    private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }
    private var trackingMouseDown = false { didSet { if trackingMouseDown != oldValue { needsDisplay = true } } }

    public init(symbolName: String, label: String, help: String, initialValue: String? = nil) {
        self.symbolName = symbolName
        super.init(frame: .zero)
        wantsLayer = true
        toolTip = help
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
        if let initialValue {
            setAccessibilityValue(initialValue)
        }
    }

    public required init?(coder: NSCoder) { fatalError() }

    public override var acceptsFirstResponder: Bool { !isHiddenOrHasHiddenAncestor }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: 1, dy: 1) }
    public override func drawFocusRingMask() {
        let r = bounds.insetBy(dx: 1, dy: 1)
        NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
    }

    public override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { needsDisplay = true }
        return ok
    }

    public override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        needsDisplay = true
        return ok
    }

    public override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    public override func mouseEntered(with event: NSEvent) { hovering = true }
    public override func mouseExited(with event: NSEvent) { hovering = false; trackingMouseDown = false }

    public override func mouseDown(with event: NSEvent) {
        trackingMouseDown = true
    }

    public override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        let shouldFire = trackingMouseDown && inside
        trackingMouseDown = false
        if shouldFire { action?() }
    }

    public func performClick() {
        action?()
    }

    public override func accessibilityPerformPress() -> Bool {
        performClick()
        return true
    }

    public override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) == true { return }
        if event.keyCode == 49 || event.keyCode == 36 || event.keyCode == 76 {
            performClick()
            return
        }
        super.keyDown(with: event)
    }

    public override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let pill = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)

        if trackingMouseDown {
            T.Colors.commandDockButtonActive.nsColor.setFill()
            pill.fill()
        } else if isPressedState {
            T.Colors.commandDockButtonPressed.nsColor.setFill()
            pill.fill()
            T.Colors.glassHighlightBorder.nsColor.setStroke()
            pill.lineWidth = 1
            pill.stroke()
        } else if hovering {
            T.Colors.commandDockButtonHover.nsColor.setFill()
            pill.fill()
        }

        let fg = (isPressedState ? T.Colors.commandDockIconPressed : T.Colors.commandDockIcon).nsColor
        let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .regular)
            .applying(.init(paletteColors: [fg]))
        if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) {
            let imgSize = sym.size
            let dst = NSRect(
                x: round((bounds.width - imgSize.width) / 2),
                y: round((bounds.height - imgSize.height) / 2),
                width: imgSize.width,
                height: imgSize.height
            )
            sym.draw(in: dst)
        }

        if showsBadgeDot {
            let dotRect = NSRect(x: bounds.width - 11, y: bounds.height - 9, width: 5, height: 5)
            T.Colors.commandDockBadgeDot.nsColor.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
        }
    }
}

/// Centered 3-icon liquid glass dock floating over the bottom of the central terminal canvas.
@MainActor
public final class SessionCommandDockView: NSView {
    public static let naturalSize = NSSize(
        width: T.Layout.commandDockPaddingX * 2
            + T.Layout.commandDockButtonWidth * 3
            + T.Layout.commandDockButtonGap * 2,
        height: T.Layout.commandDockPaddingY * 2 + T.Layout.commandDockButtonHeight
    )

    public let backdrop = GlassBackdropView(
        materialStyle: .hudWindow,
        blendingMode: .withinWindow,
        translucentTint: T.Colors.commandDockTint,
        opaqueTint: T.Colors.commandDockOpaque
    )
    private let pillClipView = CapsuleClipView()
    private let borderView = CapsuleBorderView()
    private let glassEffectView: NSView? = {
        if #available(macOS 26.0, *) {
            let v = NSGlassEffectView()
            v.style = .clear
            v.tintColor = T.Colors.commandDockGlassTint.nsColor
            if #available(macOS 27.0, *) {
                v.effectIsInteractive = true
            }
            return v
        }
        return nil
    }()

    public let commandButton = SessionCommandDockButton(
        symbolName: "command",
        label: "指令交接",
        help: "指令交接：檢視目前 session 的待確認指令 (⌘⇧K)",
        initialValue: "無待確認指令"
    )
    public let terminalButton = SessionCommandDockButton(
        symbolName: "terminal",
        label: "Inspector 終端機",
        help: "切換右側 Inspector 終端機分頁",
        initialValue: "已收合"
    )
    public let documentsButton = SessionCommandDockButton(
        symbolName: "doc.text",
        label: "Session 文件",
        help: "切換右側 Inspector 文件分頁",
        initialValue: "未選取"
    )

    public var actions = SessionCommandDockActions() {
        didSet { wireActions() }
    }

    /// Test & accessibility override forcing opaque solid fill instead of translucency.
    public var forceOpaqueForTests: Bool {
        get { backdrop.forceOpaque }
        set {
            backdrop.forceOpaque = newValue
            needsDisplay = true
        }
    }

    public var isResizing: Bool {
        get { backdrop.isResizing }
        set { backdrop.isResizing = newValue }
    }

    public var isOpaqueFallback: Bool { backdrop.isOpaqueFallback }

    public var orderedButtons: [SessionCommandDockButton] {
        [commandButton, terminalButton, documentsButton]
    }

    public override init(frame: NSRect = .zero) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.55
        layer?.shadowRadius = 16
        layer?.shadowOffset = NSSize(width: 0, height: -5)

        setAccessibilityRole(.group)
        setAccessibilityLabel("工作台捷徑")

        pillClipView.addSubview(backdrop)
        addSubview(pillClipView)
        if let glassEffectView {
            addSubview(glassEffectView)
        }
        addSubview(borderView)
        for btn in orderedButtons {
            addSubview(btn)
            btn.onKeyDown = { [weak self, weak btn] event in
                guard let self, let btn else { return false }
                return self.handleButtonKeyDown(event, from: btn)
            }
        }
        backdrop.onUpdate = { [weak self] in
            self?.syncGlassPresentation()
        }
        syncGlassPresentation()
        wireActions()
    }

    public required init?(coder: NSCoder) { fatalError() }

    public var onExitDockFocus: (() -> Void)?

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        let pill = NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        guard pill.contains(local) else { return nil }
        return super.hitTest(point)
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncGlassPresentation()
    }

    private func syncGlassPresentation() {
        let useNativeGlass = glassEffectView != nil && !backdrop.isOpaqueFallback
        pillClipView.isHidden = useNativeGlass
        borderView.isOpaqueFallback = backdrop.isOpaqueFallback
        borderView.isHidden = false
        glassEffectView?.isHidden = !useNativeGlass
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.shadowOpacity = isDark ? 0.55 : 0.22
        if #available(macOS 26.0, *), let gv = glassEffectView as? NSGlassEffectView {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                gv.style = isDark ? .clear : .regular
                gv.tintColor = isDark ? nil : T.Colors.commandDockGlassTint.nsColor
            }
        }
    }

    private func wireActions() {
        commandButton.action = { [weak self] in self?.actions.onCommand() }
        terminalButton.action = { [weak self] in self?.actions.onTerminal() }
        documentsButton.action = { [weak self] in self?.actions.onDocuments() }
    }

    private func handleButtonKeyDown(_ event: NSEvent, from button: SessionCommandDockButton) -> Bool {
        let buttons = orderedButtons
        guard let idx = buttons.firstIndex(where: { $0 === button }) else { return false }
        switch event.keyCode {
        case 53: // Escape -> return focus to terminal without sending PTY bytes
            onExitDockFocus?()
            return true
        case 123: // Left arrow
            let prev = buttons[(idx + buttons.count - 1) % buttons.count]
            window?.makeFirstResponder(prev)
            return true
        case 124: // Right arrow
            let next = buttons[(idx + 1) % buttons.count]
            window?.makeFirstResponder(next)
            return true
        case 48: // Tab / Shift-Tab inside dock
            let shift = event.modifierFlags.contains(.shift)
            if shift {
                if idx > 0 {
                    window?.makeFirstResponder(buttons[idx - 1])
                } else {
                    onExitDockFocus?()
                }
            } else {
                if idx + 1 < buttons.count {
                    window?.makeFirstResponder(buttons[idx + 1])
                } else {
                    onExitDockFocus?()
                }
            }
            return true
        default:
            return false
        }
    }

    public func updateCandidateState(count: Int, oneClickPasteable: Bool = false) {
        commandButton.showsBadgeDot = count > 0
        commandButton.setAccessibilityValue(count > 0 ? "\(count) 個待確認指令" : "無待確認指令")
        commandButton.toolTip = oneClickPasteable
            ? "點擊一次直接貼入待確認指令草稿 (⌘⇧K 開啟清單)"
            : "待確認指令 (⌘⇧K)"
    }

    public func updateInspectorState(
        inspectorVisible: Bool,
        activeTab: InspectorTab,
        handoffOpen: Bool
    ) {
        commandButton.isPressedState = handoffOpen
        let terminalOpen = inspectorVisible && activeTab == .terminal
        let documentsOpen = inspectorVisible && activeTab == .documents
        terminalButton.isPressedState = terminalOpen
        documentsButton.isPressedState = documentsOpen
        terminalButton.setAccessibilityValue(terminalOpen ? "已展開" : "已收合")
        documentsButton.setAccessibilityValue(documentsOpen ? "已展開" : "已收合")
    }

    public override func layout() {
        super.layout()
        pillClipView.frame = bounds
        backdrop.frame = pillClipView.bounds
        borderView.frame = bounds
        if let glassEffectView {
            glassEffectView.frame = bounds
            if #available(macOS 26.0, *), let gv = glassEffectView as? NSGlassEffectView {
                gv.cornerRadius = bounds.height / 2
            }
        }
        if bounds.width > 0, bounds.height > 0 {
            layer?.shadowPath = CGPath(
                roundedRect: bounds,
                cornerWidth: bounds.height / 2,
                cornerHeight: bounds.height / 2,
                transform: nil
            )
        }

        let padX = T.Layout.commandDockPaddingX
        let padY = T.Layout.commandDockPaddingY
        let w = T.Layout.commandDockButtonWidth
        let h = T.Layout.commandDockButtonHeight
        let gap = T.Layout.commandDockButtonGap
        var x = padX
        for btn in orderedButtons {
            btn.frame = NSRect(x: x, y: padY, width: w, height: h)
            x += w + gap
        }
    }
}

private final class CapsuleClipView: NSView {
    override init(frame: NSRect = .zero) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }
}

private final class CapsuleBorderView: NSView {
    var isOpaqueFallback = false {
        didSet {
            if isOpaqueFallback != oldValue { needsDisplay = true }
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2 else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let outerRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let outerPath = NSBezierPath(
            roundedRect: outerRect,
            xRadius: outerRect.height / 2,
            yRadius: outerRect.height / 2
        )

        if !isOpaqueFallback {
            // Subtle curved-glass specular sheen inside the pill without adding milky opacity.
            NSGraphicsContext.saveGraphicsState()
            outerPath.addClip()
            let sheen = isDark
                ? NSGradient(
                    colors: [
                        NSColor.white.withAlphaComponent(0.10),
                        NSColor.white.withAlphaComponent(0.02),
                        NSColor.white.withAlphaComponent(0.00),
                        NSColor.white.withAlphaComponent(0.04),
                    ],
                    atLocations: [0.0, 0.34, 0.70, 1.0],
                    colorSpace: .sRGB
                )
                : NSGradient(
                    colors: [
                        NSColor.white.withAlphaComponent(0.32),
                        NSColor.white.withAlphaComponent(0.06),
                        NSColor.white.withAlphaComponent(0.00),
                        NSColor.white.withAlphaComponent(0.14),
                    ],
                    atLocations: [0.0, 0.38, 0.75, 1.0],
                    colorSpace: .sRGB
                )
            sheen?.draw(
                from: NSPoint(x: bounds.midX, y: bounds.height),
                to: NSPoint(x: bounds.midX, y: 0),
                options: []
            )
            NSGraphicsContext.restoreGraphicsState()
        }

        T.Colors.commandDockBorder.nsColor.setStroke()
        outerPath.lineWidth = 1
        outerPath.stroke()

        // Specular top rim wrapping smoothly into the capsule shoulders.
        let innerRect = bounds.insetBy(dx: 1.0, dy: 1.0)
        let innerPath = NSBezierPath(
            roundedRect: innerRect,
            xRadius: innerRect.height / 2,
            yRadius: innerRect.height / 2
        )

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(
            x: 0,
            y: bounds.height * 0.45,
            width: bounds.width,
            height: bounds.height * 0.55
        )).addClip()
        T.Colors.commandDockTopRim.nsColor.setStroke()
        innerPath.lineWidth = 1.0
        innerPath.stroke()
        NSGraphicsContext.restoreGraphicsState()

        if !isOpaqueFallback {
            // Subtle bottom edge catchlight for thick lens depth.
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: NSRect(
                x: 0,
                y: 0,
                width: bounds.width,
                height: bounds.height * 0.35
            )).addClip()
            NSColor.white.withAlphaComponent(isDark ? 0.18 : 0.45).setStroke()
            innerPath.lineWidth = 0.75
            innerPath.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}

extension LmuxController {
    public func focusCommandDock() {
        guard let dock = root?.content.commandDockView, !dock.isHidden else { return }
        if let target = dock.orderedButtons.first(where: { !$0.isHidden && $0.acceptsFirstResponder }) {
            window.makeFirstResponder(target)
        }
    }

    public func exitCommandDockFocus() {
        guard let pane = model.selected?.zoomedPane ?? model.selected?.focusedPane else { return }
        if let s = pane.surface {
            window.makeFirstResponder(s)
        } else if let preview = pane.preview {
            window.makeFirstResponder(preview.webView)
        }
    }

    func configureCommandDock() {
        commandDockActions = SessionCommandDockActions(
            onCommand: { [weak self] in
                guard let self else { return }
                self.handleCommandDockButtonTap()
            },
            onTerminal: { [weak self] in
                guard let self else { return }
                let terminalVisible = self.model.inspectorVisible
                    && self.model.inspectorTab == .terminal
                    && !(self.root?.rightInspectorHost.isHidden ?? true)
                if terminalVisible {
                    self.toggleInspector()
                } else {
                    self.revealAndLaunchInspectorTerminal()
                }
                self.syncCommandDockState()
            },
            onDocuments: { [weak self] in
                guard let self else { return }
                self.showInspectorTab(.documents)
                self.syncCommandDockState()
            }
        )
        root?.content.commandDockView.onExitDockFocus = { [weak self] in
            self?.exitCommandDockFocus()
        }
        trackCommandDockState()
    }

    func syncCommandDockState() {
        guard let dock = root?.content.commandDockView else { return }
        let activePane = model.selected?.zoomedPane ?? model.selected?.focusedPane
        let shouldShowDock = activePane?.surface != nil
        if let content = root?.content, content.showsCommandDock != shouldShowDock {
            content.showsCommandDock = shouldShowDock
            root?.needsLayout = true
        }
        let sourcePane = model.commandDockPane
        let items = sourcePane?.commandHandoffs.items ?? []
        let count = items.count
        if commandHandoffPanel.isOpen && sourcePane == nil && dock.isHidden {
            closeCommandHandoffPopover(returnFocusToDock: false)
            return
        }
        let oneClickPasteable = count == 1 && items.first.map { Self.isCommandPasteable($0.handoff.kind) } == true
        dock.updateCandidateState(count: count, oneClickPasteable: oneClickPasteable)
        dock.updateInspectorState(
            inspectorVisible: model.inspectorVisible && !(root?.rightInspectorHost.isHidden ?? true),
            activeTab: model.inspectorTab,
            handoffOpen: isCommandHandoffPopoverShown
        )
        syncOpenCommandHandoffSourceIfNeeded()
    }

    private func trackCommandDockState() {
        guard !didShutdown else { return }
        withObservationTracking {
            _ = model.selectedID
            let ws = model.selected
            _ = ws?.zoomedPane?.id
            _ = ws?.focusedPane?.id
            let pane = model.commandDockPane
            _ = pane?.id
            _ = pane?.commandHandoffs.sessionID
            _ = pane?.commandHandoffs.generation
            _ = pane?.commandHandoffs.turnGeneration
            _ = pane?.commandHandoffs.completedTurnUUID
            _ = pane?.commandHandoffs.replyVersion
            _ = pane?.commandHandoffs.items.count
            _ = model.inspectorVisible
            _ = model.inspectorTab
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, !self.didShutdown else { return }
                    self.trackCommandDockState()
                }
            }
        }
        syncCommandDockState()
    }
}
