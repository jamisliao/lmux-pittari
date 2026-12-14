import AppKit
import SwiftUI
import LmuxTokens

private typealias T = LmuxTokens

// MARK: - Right Inspector Backdrop (1:1 Apple Liquid Glass)

@MainActor
public final class RightInspectorBackdrop: GlassBackdropView {
    public init(frame: NSRect = .zero) {
        super.init(
            frame: frame,
            materialStyle: .sidebar,
            translucentTint: T.Colors.rightSidebarTint,
            opaqueTint: T.Colors.sidebarBackground
        )
    }

    public required init?(coder: NSCoder) { fatalError() }
}

// MARK: - Vertical Resize Handle (Shared)

@MainActor
public final class VerticalResizeHandle: NSView {
    public var onDrag: ((CGFloat) -> Void)?
    public var onDragStateChange: ((Bool) -> Void)?
    public private(set) var isDragging = false

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override var mouseDownCanMoveWindow: Bool { false }
    public override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

    public override func mouseDown(with event: NSEvent) {
        isDragging = true
        onDragStateChange?(true)
    }

    public override func mouseDragged(with event: NSEvent) {
        guard isDragging, let sv = superview else { return }
        onDrag?(sv.convert(event.locationInWindow, from: nil).x)
    }

    public override func mouseUp(with event: NSEvent) {
        isDragging = false
        onDragStateChange?(false)
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { cancelDragIfNeeded() }
    }

    public func cancelDragIfNeeded() {
        if isDragging {
            isDragging = false
            onDragStateChange?(false)
        }
    }
}

public typealias RightInspectorResizeHandle = VerticalResizeHandle

// MARK: - Right Inspector View

public struct RightInspectorView<PreviewContent: View, DigestContent: View, TraceContent: View, AskContent: View>: View {
    @Bindable var model: AppModel
    var onSelectTab: ((InspectorTab) -> Void)?
    var onLeavePreview: (() -> Void)?
    @ViewBuilder let previewContent: () -> PreviewContent
    let documentsContent: () -> AnyView
    @ViewBuilder let digestContent: () -> DigestContent
    @ViewBuilder let traceContent: () -> TraceContent
    let terminalContent: () -> AnyView
    @ViewBuilder let askContent: () -> AskContent

    public init(
        model: AppModel,
        onSelectTab: ((InspectorTab) -> Void)? = nil,
        onLeavePreview: (() -> Void)? = nil,
        @ViewBuilder previewContent: @escaping () -> PreviewContent,
        documentsContent: @escaping () -> AnyView = { AnyView(EmptyView()) },
        @ViewBuilder digestContent: @escaping () -> DigestContent,
        @ViewBuilder traceContent: @escaping () -> TraceContent,
        terminalContent: @escaping () -> AnyView = { AnyView(EmptyView()) },
        @ViewBuilder askContent: @escaping () -> AskContent
    ) {
        self.model = model
        self.onSelectTab = onSelectTab
        self.onLeavePreview = onLeavePreview
        self.previewContent = previewContent
        self.documentsContent = documentsContent
        self.digestContent = digestContent
        self.traceContent = traceContent
        self.terminalContent = terminalContent
        self.askContent = askContent
    }

    public static func visibleTabs(hasAsk: Bool) -> [InspectorTab] {
        hasAsk ? [.ask, .preview, .documents, .digest, .trace, .terminal] : [.preview, .documents, .digest, .trace, .terminal]
    }

    public static func tabLabel(_ tab: InspectorTab, compact: Bool) -> String {
        switch tab {
        case .ask: return "待確認"
        case .preview: return compact ? "預覽" : "即時預覽"
        case .documents: return "文件"
        case .digest: return compact ? "脈絡" : "脈絡摘要"
        case .terminal: return "終端機"
        case .trace: return compact ? "記錄" : "執行記錄"
        }
    }

    private var activeAskSession: AskSession? {
        guard let paneID = model.selected?.focusedPane?.id else { return nil }
        return model.askStore.activeSession(for: paneID)
    }

    private var hasAsk: Bool { activeAskSession != nil }
    public var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                headerBar(width: geometry.size.width)
            }
            .frame(height: 38)
            Divider()
                .overlay(T.Colors.glassBorder.color)

            ZStack {
                switch model.inspectorTab {
                case .ask:
                    if hasAsk {
                        askContent()
                    } else {
                        nonAskFallbackContent
                    }
                case .preview:
                    previewContent()
                case .documents:
                    documentsContent()
                case .digest:
                    digestContent()
                case .terminal:
                    terminalContent()
                case .trace:
                    traceContent()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var nonAskFallbackContent: some View {
        switch model.lastNonAskInspectorTab {
        case .documents: documentsContent()
        case .digest: digestContent()
        case .terminal: terminalContent()
        case .trace: traceContent()
        case .preview, .ask: previewContent()
        }
    }

    private func headerBar(width: CGFloat) -> some View {
        let tabs = Self.visibleTabs(hasAsk: hasAsk)
        let unanswered = activeAskSession.map { max(0, $0.spec.questions.count - $0.answeredCount) } ?? 0
        let narrow = width < 340
        return HStack(spacing: 2) {
            ForEach(tabs, id: \.self) { tab in
                tabButton(
                    tab,
                    label: Self.tabLabel(tab, compact: hasAsk || width < 480),
                    icon: iconName(for: tab),
                    badgeCount: tab == .ask ? unanswered : 0,
                    showIcon: !narrow && (!hasAsk || model.inspectorTab == tab),
                    compactMode: hasAsk || narrow
                )
            }
        }
        .padding(2.5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(T.Colors.glassCard.color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(T.Colors.glassBorder.color, lineWidth: 0.5)
        )
        .padding(.horizontal, 10)
        .frame(height: 38)
    }

    private func iconName(for tab: InspectorTab) -> String {
        switch tab {
        case .ask: return "questionmark.bubble"
        case .preview: return "eye"
        case .documents: return "doc.text"
        case .digest: return "sparkles"
        case .terminal: return "terminal"
        case .trace: return "list.bullet.rectangle"
        }
    }

    @ViewBuilder
    private func tabButton(
        _ tab: InspectorTab,
        label: String,
        icon: String,
        badgeCount: Int,
        showIcon: Bool,
        compactMode: Bool
    ) -> some View {
        let isSelected = model.inspectorTab == tab
        Button {
            if let onSelectTab {
                onSelectTab(tab)
            } else {
                let wasPreview = model.inspectorTab == .preview
                if tab != .ask {
                    model.lastNonAskInspectorTab = tab
                    model.inspectorAutoOpenedByAsk = false
                }
                model.inspectorTab = tab
                if wasPreview && tab != .preview {
                    onLeavePreview?()
                }
            }
        } label: {
            HStack(spacing: 4) {
                if showIcon {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .medium))
                }
                Text(label)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(T.Colors.accent.color.opacity(0.22)))
                        .foregroundColor(T.Colors.accent.color)
                }
            }
            .padding(.horizontal, compactMode ? 2 : 6)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? Self.tabPillFillColor(selected: true).color : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: isSelected
                                ? [T.Colors.chromeChipHighlight.color, T.Colors.glassBorder.color]
                                : [.clear, .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
            )
            .foregroundColor(isSelected ? T.Colors.textPrimary.color : T.Colors.textSecondary.color)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    public static func tabPillFillColor(selected: Bool) -> LmuxTokens.DynamicColor {
        selected ? T.Colors.chromeChipFill : T.Colors.glassCard
    }
}

public extension RightInspectorView where AskContent == EmptyView {
    init(
        model: AppModel,
        onSelectTab: ((InspectorTab) -> Void)? = nil,
        onLeavePreview: (() -> Void)? = nil,
        @ViewBuilder previewContent: @escaping () -> PreviewContent,
        @ViewBuilder digestContent: @escaping () -> DigestContent,
        @ViewBuilder traceContent: @escaping () -> TraceContent
    ) {
        self.init(
            model: model,
            onSelectTab: onSelectTab,
            onLeavePreview: onLeavePreview,
            previewContent: previewContent,
            digestContent: digestContent,
            traceContent: traceContent,
            askContent: { EmptyView() }
        )
    }
}

// MARK: - Inspector Container View

public struct InspectorContainerView: View {
    @Bindable var model: AppModel
    let controller: LmuxController
    var hudClock: AgentHUDClock?

    public init(model: AppModel, controller: LmuxController, hudClock: AgentHUDClock? = nil) {
        self.model = model
        self.controller = controller
        self.hudClock = hudClock
    }

    public var body: some View {
        let workspace = model.selected
        let snapshot = model.gitDiffService.snapshot
        return RightInspectorView(
            model: model,
            onSelectTab: { [weak controller] tab in
                controller?.showInspectorTab(tab)
            },
            onLeavePreview: { [weak controller] in
                controller?.focusCurrent()
            },
            previewContent: {
                InspectorPreviewPane(
                    coordinator: controller.previewCoordinator,
                    workspaceCwd: snapshot.repoRoot ?? snapshot.cwd ?? workspace?.focusedPane?.cwd,
                    candidates: snapshot.previewRoot == nil ? [] : snapshot.previewCandidates
                ) { [weak controller] url in
                    controller?.openScopedGitPreview(url, from: snapshot, workspace: workspace)
                }
            },
            documentsContent: { [weak controller] in
                let pane = model.hudPane
                return AnyView(InspectorDocumentsView(
                    documents: pane?.sessionDocuments ?? [],
                    workspaceCwd: pane?.cwd ?? snapshot.repoRoot ?? snapshot.cwd,
                    onOpenPreview: { [weak controller] doc in
                        controller?.openSessionDocument(doc, in: pane, newTab: false)
                    },
                    onOpenInTab: { [weak controller] doc in
                        controller?.openSessionDocument(doc, in: pane, newTab: true)
                    },
                    onRevealInFinder: { [weak controller] doc in
                        controller?.revealSessionDocument(doc, in: pane)
                    }
                ))
            },
            digestContent: {
                InspectorDigestView(snapshot: model.workspaceDigest, availability: model.digestAvailability)
            },
            traceContent: {
                let display = model.telemetryStore?.display(for: model.hudPane) ?? PaneTelemetryDisplay()
                let now = hudClock?.now ?? Date()
                let demand = AgentHUDClock.Demand(
                    isTimingActivity: display.isTimingActivity
                        || display.subagentActivities.contains { $0.isRunning && $0.startedAt != nil },
                    expiresAt: display.nextQuotaExpiry(at: now)
                )
                InspectorTraceView(display: display, now: now)
                    .onChange(of: demand, initial: true) { _, newDemand in hudClock?.setDemand(newDemand, for: .trace) }
                    .onDisappear { hudClock?.setDemand(.init(), for: .trace) }
            },
            terminalContent: { AnyView(InspectorTerminalView(workspace: workspace, controller: controller)) },
            askContent: { [weak controller] in
                if let paneID = model.selected?.focusedPane?.id,
                   let session = model.askStore.activeSession(for: paneID) {
                    InspectorAskView(
                        session: session,
                        queueCount: model.askStore.pendingCount(for: paneID),
                        onOpenPreview: { [weak controller] url in
                            if let sel = controller?.model.selected {
                                controller?.openInInspectorPreview(url, workspace: sel)
                            }
                        },
                        onOpenPreviewWithRoot: { [weak controller] url, root in
                            if let sel = controller?.model.selected {
                                controller?.openInInspectorPreview(url, workspace: sel, approvedRoot: root)
                            }
                        },
                        onSubmit: { [weak controller] in
                            guard let controller else { return }
                            _ = controller.model.askStore.submit(sessionID: session.id)
                            controller.focusCurrent()
                        },
                        onCancel: { [weak controller] in
                            guard let controller else { return }
                            controller.model.askStore.cancel(sessionID: session.id)
                            controller.focusCurrent()
                        }
                    )
                    .task(id: session.id) {
                        controller?.reloadStaleAskDigest(for: session)
                    }
                    .id(session.id)
                }
            }
        )
    }
}
