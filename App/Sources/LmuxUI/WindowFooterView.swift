import AppKit
import SwiftUI
import LmuxTokens
import LmuxTranscript

private typealias T = LmuxTokens

// MARK: - Footer Backdrop (1:1 Apple Liquid Glass)

@MainActor
public final class FooterBackdrop: GlassBackdropView {
    public init(frame: NSRect = .zero) {
        super.init(
            frame: frame,
            materialStyle: .sidebar,
            translucentTint: T.Colors.footerBackground,
            opaqueTint: T.Colors.sidebarBackground
        )
    }

    public required init?(coder: NSCoder) { fatalError() }
}

// MARK: - Footer Presentation Model

public struct FooterPresentation: Equatable {
    public let modelText: String
    public let sessionName: String?
    public let effortText: String?
    public let agentState: AgentDisplay
    public let statusText: String?
    public let latestToolText: String?
    public let latestToolArg: String?
    public let turnsText: String
    public let rendererText: String
    public let contextPercentText: String
    public let contextTokensText: String?
    public let contextRatio: Double?
    public let gitBranchText: String
    public let gitChangesText: String
    public let gitAddedText: String?
    public let gitDeletedText: String?
    public let elapsedText: String?
    public let runningSubagentCount: Int?
    fileprivate let quotaPeriods: [String]
    public var quotaText: String? { quotaPeriods.isEmpty ? nil : quotaPeriods.joined(separator: " · ") }
    fileprivate let timesActivity: Bool
    fileprivate let quotaExpiry: Date?

    public init(
        modelText: String,
        sessionName: String? = nil,
        effortText: String? = nil,
        agentState: AgentDisplay = .idle,
        statusText: String? = nil,
        latestToolText: String? = nil,
        latestToolArg: String? = nil,
        turnsText: String,
        rendererText: String,
        contextPercentText: String,
        contextTokensText: String? = nil,
        contextRatio: Double?,
        gitBranchText: String,
        gitChangesText: String,
        gitAddedText: String? = nil,
        gitDeletedText: String? = nil,
        elapsedText: String? = nil,
        runningSubagentCount: Int? = nil,
        quotaPeriods: [String] = [],
        timesActivity: Bool = false,
        quotaExpiry: Date? = nil
    ) {
        self.modelText = modelText
        self.sessionName = sessionName
        self.effortText = effortText
        self.agentState = agentState
        self.statusText = statusText
        self.latestToolText = latestToolText
        self.latestToolArg = latestToolArg
        self.turnsText = turnsText
        self.rendererText = rendererText
        self.contextPercentText = contextPercentText
        self.contextTokensText = contextTokensText
        self.contextRatio = contextRatio
        self.gitBranchText = gitBranchText
        self.gitChangesText = gitChangesText
        self.gitAddedText = gitAddedText
        self.gitDeletedText = gitDeletedText
        self.elapsedText = elapsedText
        self.runningSubagentCount = runningSubagentCount
        self.quotaPeriods = quotaPeriods
        self.timesActivity = timesActivity
        self.quotaExpiry = quotaExpiry
    }
}

private struct FooterHoverButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverLabel(configuration: configuration)
    }

    private struct HoverLabel: View {
        let configuration: Configuration
        @State private var hovered = false

        var body: some View {
            configuration.label
                .background(
                    Capsule()
                        .fill(hovered || configuration.isPressed ? T.Colors.glassCardHover.color : Color.clear)
                )
                .onHover { hovered = $0 }
        }
    }
}

// MARK: - Window Footer View

public struct WindowFooterView: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private static let pillHeight: CGFloat = 34
    var telemetry: PaneTelemetryDisplay?
    var git: GitDiffSnapshot?
    var onInspectTab: ((InspectorTab) -> Void)?
    var onToggleInspector: (() -> Void)?
    var hudClock: AgentHUDClock?

    public init(
        model: AppModel,
        telemetry: PaneTelemetryDisplay? = nil,
        git: GitDiffSnapshot? = nil,
        onInspectTab: ((InspectorTab) -> Void)? = nil,
        onToggleInspector: (() -> Void)? = nil,
        hudClock: AgentHUDClock? = nil
    ) {
        self.model = model
        self.telemetry = telemetry
        self.git = git
        self.onInspectTab = onInspectTab
        self.onToggleInspector = onToggleInspector
        self.hudClock = hudClock
    }

    public static func presentation(
        telemetry: PaneTelemetryDisplay?, git: GitDiffSnapshot?, now: Date = Date()
    ) -> FooterPresentation {
        let model = telemetry?.model ?? "—"
        let agentState = telemetry?.agentDisplay ?? .idle
        let statusText: String?
        switch agentState {
        case .needsInput(let detail):
            statusText = detail.flatMap { $0.isEmpty ? nil : $0 } ?? "等待回應"
        case .failed(let detail):
            statusText = detail.flatMap { $0.isEmpty ? nil : $0 } ?? "失敗"
        case .idle, .running, .done:
            statusText = nil
        }

        let latestToolText: String?
        let latestToolArg: String?
        if let lastTool = telemetry?.toolCalls.last {
            let prefix: String
            switch lastTool.status {
            case .running: prefix = "▶"
            case .succeeded: prefix = "✓"
            case .failed: prefix = "✕"
            case .interrupted: prefix = "⏹"
            }
            latestToolText = "\(prefix) \(lastTool.name)"
            latestToolArg = lastTool.argument?.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            latestToolText = nil
            latestToolArg = nil
        }
        let turns: String
        if let t = telemetry, t.turnCount > 0 {
            turns = "Turn \(t.turnCount)"
        } else {
            turns = "—"
        }
        let renderer = "Metal"
        let percentText: String
        let tokensText: String?
        let ratio: Double?
        let hasTelemetry = telemetry.map { $0.isActiveAgent || $0.model != nil || $0.contextUsedTokens > 0 || $0.agentDisplay != .idle } ?? false
        if let t = telemetry, hasTelemetry, t.contextLimitTokens > 0, t.contextPercent.isFinite {
            let clamped = min(max(t.contextPercent, 0), 1)
            percentText = "\(Int((clamped * 100).rounded()))%"
            ratio = clamped
            tokensText = "\(InspectorTraceView.formatTokens(t.contextUsedTokens)) / \(InspectorTraceView.formatTokens(t.contextLimitTokens))"
        } else {
            percentText = "—"
            ratio = nil
            tokensText = nil
        }
        let isRepo = git?.isGitRepo == true
        let branch = (isRepo ? git?.branch : nil) ?? "—"
        let added = git?.totalAdded ?? 0
        let deleted = git?.totalDeleted ?? 0
        let addedText = isRepo ? "+\(added)\(git?.hasDeferredAdditions == true ? "…" : "")" : nil
        let deletedText = isRepo ? "-\(deleted)" : nil
        let changes = addedText.map { "\($0) -\(deleted)" } ?? "—"
        let elapsed = telemetry?.activityElapsed(at: now).map(AgentHUDText.duration)
        let quota = quotaSummary(for: telemetry, now: now)

        return FooterPresentation(
            modelText: model,
            sessionName: telemetry?.sessionName,
            effortText: telemetry?.effortLevel?.capitalized,
            agentState: agentState,
            statusText: statusText,
            latestToolText: latestToolText,
            latestToolArg: (latestToolArg?.isEmpty == false) ? latestToolArg : nil,
            turnsText: turns,
            rendererText: renderer,
            contextPercentText: percentText,
            contextTokensText: tokensText,
            contextRatio: ratio,
            gitBranchText: branch,
            gitChangesText: changes,
            gitAddedText: addedText,
            gitDeletedText: deletedText,
            elapsedText: elapsed,
            runningSubagentCount: hasTelemetry ? telemetry?.runningSubagentCount : nil,
            quotaPeriods: quota?.periods ?? [],
            timesActivity: telemetry?.isTimingActivity == true,
            quotaExpiry: quota?.expiresAt
        )
    }

    private static func quotaSummary(
        for telemetry: PaneTelemetryDisplay?, now: Date
    ) -> (periods: [String], expiresAt: Date?)? {
        guard let telemetry, let product = telemetry.quotaProduct, product != .agy,
              let limits = telemetry.rateLimits else { return nil }
        var expiry: Date?
        let summaries = AgentQuotaRow.rows(for: product, limits: limits, now: now).compactMap { row -> String? in
            let name = row.period == .fiveHour ? "5h" : "7d"
            if row.isWaitingForUpdate { return "\(name) 等待更新" }
            var fields = [row.usedPercentage.map(AgentHUDText.percentage)].compactMap { $0 }
            if let seconds = row.resetCountdownSeconds,
               let reset = (row.period == .fiveHour ? limits.fiveHour : limits.sevenDay)?.resetsAt {
                fields.append(AgentHUDText.duration(TimeInterval(seconds)))
                expiry = max(expiry ?? reset, reset)
            }
            return fields.isEmpty ? nil : "\(name) \(fields.joined(separator: " "))"
        }
        return summaries.isEmpty ? nil : (summaries, expiry)
    }

    static func usesStackedMetrics(at width: CGFloat) -> Bool {
        width < 790
    }

    public var body: some View {
        let telem = telemetry ?? model.telemetryStore?.display(for: model.hudPane)
        let git = git ?? model.gitDiffService.snapshot
        let presentation = Self.presentation(telemetry: telem, git: git, now: hudClock?.now ?? Date())

        GeometryReader { geometry in
            let compact = Self.usesStackedMetrics(at: geometry.size.width)
            let countdown = presentation.quotaExpiry
            let demand = AgentHUDClock.Demand(
                isTimingActivity: !compact && presentation.timesActivity,
                expiresAt: countdown
            )
            HStack(spacing: compact ? 6 : 9) {
                sessionButton(presentation, compact: compact)
                if let ratio = presentation.contextRatio {
                    Button {
                        onInspectTab?(.trace)
                    } label: {
                        FooterContextMeter(ratio: ratio, percent: presentation.contextPercentText)
                            .frame(
                                minWidth: 72,
                                idealWidth: min(160, max(116, geometry.size.width * 0.2)),
                                maxWidth: min(160, max(116, geometry.size.width * 0.2))
                            )
                            .frame(height: Self.pillHeight)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(FooterHoverButtonStyle())
                    .modifier(pill)
                    .layoutPriority(1)
                    .accessibilityIdentifier("footer-context-meter")
                    .accessibilityLabel("Context 用量：\(presentation.contextPercentText)")
                    .help("Context 用量：\(presentation.contextPercentText)（點擊開啟執行記錄）")
                }
                Spacer(minLength: 0)
                if presentation.modelText != "—" || presentation.quotaText != nil {
                    metricsButton(presentation, compact: compact)
                }
                tools(presentation, compact: compact, availableWidth: geometry.size.width)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .onChange(of: demand, initial: true) { _, demand in
                hudClock?.setDemand(demand, for: .footer)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: T.Layout.footerHeight)
        .onDisappear { hudClock?.setDemand(.init(), for: .footer) }
    }

    private var pill: FooterPill {
        FooterPill(reduceTransparency: reduceTransparency)
    }

    private func sessionButton(_ presentation: FooterPresentation, compact: Bool) -> some View {
        let (phase, tint) = switch presentation.agentState {
        case .running: ("執行中", T.Colors.statusRunningText.color)
        case .needsInput: ("等待回應", T.Colors.statusNeedsInputText.color)
        case .done: ("已完成", T.Colors.statusDoneText.color)
        case .failed: ("失敗", T.Colors.diffRemovedFg.color)
        case .idle: ("閒置", T.Colors.textSecondary.color)
        }
        let elapsed = compact ? nil : presentation.elapsedText
        let count = presentation.runningSubagentCount ?? 0
        let children = !compact && count > 0 ? "\(count) 個子 agent" : nil
        let labels = [presentation.sessionName, phase, elapsed, children].compactMap { $0 }
        let help = [presentation.sessionName, presentation.statusText].compactMap { $0 }.joined(separator: " · ")
        return Button {
            onInspectTab?(.trace)
        } label: {
            HStack(spacing: 6) {
                Circle().fill(tint).frame(width: 6, height: 6)
                if let name = presentation.sessionName {
                    Text(name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(T.Colors.textPrimary.color)
                        .frame(maxWidth: 160, alignment: .leading)
                }
                if !compact || presentation.sessionName == nil {
                    Text(phase).foregroundStyle(tint).fixedSize()
                }
                if let elapsed { Text(elapsed).monospacedDigit().fixedSize() }
                if children != nil {
                    Label("\(count)", systemImage: "person.2").monospacedDigit().fixedSize()
                }
            }
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(T.Colors.textSecondary.color)
            .padding(.horizontal, compact ? 8 : 11)
            .frame(height: Self.pillHeight)
            .contentShape(Capsule())
        }
        .buttonStyle(FooterHoverButtonStyle())
        .modifier(pill)
        .accessibilityLabel("執行記錄 · \(labels.joined(separator: " · "))")
        .help(help.isEmpty ? "執行記錄" : help)
    }

    private func metricsButton(_ presentation: FooterPresentation, compact: Bool) -> some View {
        let hasModel = presentation.modelText != "—"
        let periods = presentation.quotaPeriods
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1))
            : AnyLayout(HStackLayout(spacing: 9))
        let labels = [hasModel ? presentation.modelText : nil, presentation.effortText.map { "思考程度 \($0)" },
                      presentation.quotaText].compactMap { $0 }

        return Button {
            onInspectTab?(.trace)
        } label: {
            layout {
                if hasModel {
                    HStack(spacing: 5) {
                        Text(presentation.modelText)
                            .foregroundStyle(T.Colors.textSecondary.color)
                            .truncationMode(.tail)
                            .frame(maxWidth: 138, alignment: .leading)
                        if let effort = presentation.effortText {
                            Text(effort)
                                .fontWeight(.semibold)
                                .foregroundStyle(T.Colors.statusRunningText.color)
                        }
                    }
                    .font(.system(size: compact && !periods.isEmpty ? 10 : 12))
                }
                if !periods.isEmpty {
                    if hasModel && !compact { separator }
                    HStack(spacing: compact ? 6 : 9) {
                        ForEach(periods.indices, id: \.self) { index in
                            if index > 0 { separator }
                            Text(periods[index])
                                .truncationMode(.tail)
                        }
                    }
                    .font(.system(size: compact ? 11 : 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(T.Colors.textPrimary.color)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, compact ? 8 : 11)
            .frame(height: Self.pillHeight)
            .contentShape(Capsule())
        }
        .buttonStyle(FooterHoverButtonStyle())
        .modifier(pill)
        .layoutPriority(0.5)
        .accessibilityLabel(labels.joined(separator: " · "))
        .help(labels.joined(separator: " · "))
    }

    private var separator: some View {
        Rectangle()
            .fill(T.Colors.glassBorder.color)
            .frame(width: 1, height: 11)
            .accessibilityHidden(true)
    }

    private func tools(_ presentation: FooterPresentation, compact: Bool, availableWidth: CGFloat) -> some View {
        let size: CGFloat = compact ? 25 : 28
        let maxBranchWidth = min(140, max(72, availableWidth * 0.14))
        return HStack(spacing: 2) {
            if let added = presentation.gitAddedText, let removed = presentation.gitDeletedText {
                let gitLabel = "Git 變更：\(presentation.gitBranchText)，\(presentation.gitChangesText)"
                Group {
                    if compact {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(T.Colors.textSecondary.color)
                            .frame(width: size, height: 26)
                    } else {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(T.Colors.textSecondary.color)
                            Text(presentation.gitBranchText)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(T.Colors.textPrimary.color)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: maxBranchWidth, alignment: .leading)
                            Text(added)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(T.Colors.diffAddedFg.color)
                                .fixedSize()
                                .layoutPriority(2)
                            Text(removed)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(T.Colors.diffRemovedFg.color)
                                .fixedSize()
                                .layoutPriority(2)
                        }
                        .padding(.horizontal, 7)
                        .frame(height: 26)
                        .layoutPriority(1)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(gitLabel)
                .accessibilityIdentifier("footer-git-button")
                .help(gitLabel)
            }
            iconButton("eye", label: "即時預覽", width: size) { onInspectTab?(.preview) }
                .fixedSize()
                .layoutPriority(3)
            iconButton("sidebar.right", label: "切換右側欄 (⌥⌘B)", width: size, active: model.inspectorVisible) {
                if let onToggleInspector { onToggleInspector() } else { model.inspectorVisible.toggle() }
            }
            .fixedSize()
            .layoutPriority(3)
        }
        .padding(.horizontal, 3)
        .frame(height: Self.pillHeight)
        .modifier(pill)
        .layoutPriority(2)
    }

    private func iconButton(
        _ symbol: String, label: String, width: CGFloat, active: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(active ? T.Colors.statusRunningText.color : T.Colors.textSecondary.color)
                .frame(width: width, height: 26)
                .contentShape(Capsule())
        }
        .buttonStyle(FooterHoverButtonStyle())
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct FooterPill: ViewModifier {
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        content
            .background(reduceTransparency ? T.Colors.sidebarBackground.color : T.Colors.glassCard.color, in: Capsule())
            .overlay {
                Capsule().strokeBorder(
                    LinearGradient(colors: [T.Colors.glassHighlightBorder.color, T.Colors.glassBorder.color],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
            }
    }
}

private struct FooterContextMeter: View {
    let ratio: Double
    let percent: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fill = 0.0

    var body: some View {
        HStack {
            Text("Context").font(.system(size: 11, weight: .medium))
            Spacer(minLength: 6)
            Text(percent).font(.system(size: 12, weight: .semibold)).monospacedDigit()
        }
        .foregroundStyle(T.Colors.textPrimary.color)
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background {
            GeometryReader { geometry in
                Rectangle()
                    .fill(T.Colors.activePaneRing.color.opacity(0.32))
                    .overlay(alignment: .trailing) {
                        if fill > 0 { Rectangle().fill(T.Colors.statusRunningText.color.opacity(0.48)).frame(width: 1) }
                    }
                    .frame(width: geometry.size.width * fill)
            }
            .clipShape(Capsule())
        }
        .onChange(of: ratio, initial: true) { _, value in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.65)) { fill = value }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Context")
        .accessibilityValue(percent)
    }
}
