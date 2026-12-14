import SwiftUI
import LmuxSessions
import LmuxTokens

private typealias T = LmuxTokens

public struct InspectorDigestView: View {
    public enum DisplayState: Equatable {
        case content(overview: String?, chunks: [WorkspaceDigestChunk])
        case empty
        case unavailable(title: String, detail: String)
    }

    private let snapshot: WorkspaceDigestSnapshot?
    private let availability: LocalDigestAvailability

    public init(snapshot: WorkspaceDigestSnapshot?, availability: LocalDigestAvailability) {
        self.snapshot = snapshot
        self.availability = availability
    }

    public static func displayState(
        for snapshot: WorkspaceDigestSnapshot?,
        availability: LocalDigestAvailability
    ) -> DisplayState {
        if let snapshot, snapshot.isCurrent() {
            let overview = snapshot.overview?.trimmingCharacters(in: .whitespacesAndNewlines)
            let visibleOverview = overview.flatMap { $0.isEmpty ? nil : $0 }
            if visibleOverview != nil || !snapshot.chunks.isEmpty {
                return .content(overview: visibleOverview, chunks: snapshot.chunks)
            }
        }

        switch availability {
        case .available:
            return .empty
        case .unsupportedOS:
            return .unavailable(
                title: "此 macOS 版本不支援脈絡摘要",
                detail: "背景摘要需要 macOS 26 或更新版本。"
            )
        case .appleIntelligenceNotEnabled:
            return .unavailable(
                title: "尚未啟用 Apple Intelligence",
                detail: "請在「系統設定」的「Apple Intelligence 與 Siri」中啟用。"
            )
        case .modelNotReady:
            return .unavailable(
                title: "本機模型尚未就緒",
                detail: "模型就緒後，lmux 會在背景整理近期對話。"
            )
        case .unavailable(let reason):
            return .unavailable(title: "本機摘要無法使用", detail: reason)
        }
    }

    public var body: some View {
        Group {
            switch Self.displayState(for: snapshot, availability: availability) {
            case .content(let overview, let chunks):
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if let overview {
                            overviewCard(overview, updatedAt: snapshot?.updatedAt)
                        }
                        if !chunks.isEmpty {
                            sectionHeading("最近 3 小時時間軸", icon: "clock")
                            ForEach(chunks) { chunk in
                                timelineCard(chunk)
                            }
                        }
                    }
                    .padding(12)
                }
            case .empty:
                status(
                    icon: "clock",
                    title: "尚無近期脈絡摘要",
                    detail: "累積足夠的對話後，lmux 會在背景整理摘要。"
                )
            case .unavailable(let title, let detail):
                status(icon: "sparkles", title: title, detail: detail)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func overviewCard(_ overview: String, updatedAt: Date?) -> some View {
        card {
            sectionHeading("工作區脈絡總結", icon: "sparkles")
            summaryText(overview)
            if let updatedAt {
                Text("更新於 \(updatedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.system(size: 10))
                    .foregroundStyle(T.Colors.textTertiary.color)
            }
        }
    }

    private func timelineCard(_ chunk: WorkspaceDigestChunk) -> some View {
        card {
            let start = chunk.startTimestamp.formatted(Self.clockFormat)
            let end = chunk.endTimestamp.formatted(Self.clockFormat)
            Text("\(start)–\(end)")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(T.Colors.textSecondary.color)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(T.Colors.glassSurfaceRecessed.color, in: Capsule())
                .accessibilityLabel("\(start) 至 \(end)")
            summaryText(chunk.summary)
        }
    }

    private static var clockFormat: Date.VerbatimFormatStyle {
        Date.VerbatimFormatStyle(
            format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
            locale: Locale(identifier: "en_US_POSIX"),
            timeZone: .current,
            calendar: .current
        )
    }

    private func sectionHeading(_ title: String, icon: String) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: icon)
                .accessibilityHidden(true)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(T.Colors.textPrimary.color)
        .accessibilityAddTraits(.isHeader)
    }

    private func summaryText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(T.Colors.textPrimary.color)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    private func card(@ViewBuilder content: () -> some View) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(alignment: .leading, spacing: 8, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(T.Colors.glassCard.color, in: shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [T.Colors.glassHighlightBorder.color, T.Colors.glassBorder.color],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
            }
    }

    private func status(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(T.Colors.textTertiary.color)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(T.Colors.textPrimary.color)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(T.Colors.textSecondary.color)
        }
        .multilineTextAlignment(.center)
        .padding(16)
    }
}
