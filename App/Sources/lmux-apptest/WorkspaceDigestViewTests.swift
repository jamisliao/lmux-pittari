// @feature: ask-context-ai-digest.feature

import Foundation
import LmuxSessions
import LmuxUI

// @scenario: 脈絡摘要分頁在任何模型狀態下顯示有效快取
// @scenario: 脈絡摘要分頁僅在沒有有效快取時依模型狀態顯示提示
@MainActor
func runWorkspaceDigestViewChecks(_ report: Report) {
    let unavailableStates: [(LocalDigestAvailability, String, String)] = [
        (.unsupportedOS, "此 macOS 版本不支援脈絡摘要", "背景摘要需要 macOS 26 或更新版本。"),
        (.appleIntelligenceNotEnabled, "尚未啟用 Apple Intelligence",
         "請在「系統設定」的「Apple Intelligence 與 Siri」中啟用。"),
        (.modelNotReady, "本機模型尚未就緒", "模型就緒後，lmux 會在背景整理近期對話。"),
        (.unavailable("此裝置不支援 Apple Intelligence"), "本機摘要無法使用", "此裝置不支援 Apple Intelligence"),
    ]
    let start = Date(timeIntervalSince1970: 10_000)
    let end = start.addingTimeInterval(120)
    let chunk = WorkspaceDigestChunk(
        id: 1, sessionID: "session", cwd: "/digest",
        startTurn: 1, endTurn: 2, startTimestamp: start, endTimestamp: end,
        summary: "確認索引流程並補齊測試。", createdAt: end
    )
    let overview = "完成索引調整。待驗證跨工作區隔離。"
    let populated = WorkspaceDigestSnapshot(cwd: "/digest", overview: overview, chunks: [chunk])
    let summary = WorkspaceDigestSnapshot(cwd: "/digest", overview: overview)
    let timeline = WorkspaceDigestSnapshot(cwd: "/digest", chunks: [chunk])
    let availabilityStates: [LocalDigestAvailability] = [.available] + unavailableStates.map { $0.0 }
    for availability in availabilityStates {
        report.check(
            "Inspector shows the cached overview and timeline for \(availability)",
            InspectorDigestView.displayState(for: populated, availability: availability)
                == .content(overview: overview, chunks: [chunk])
        )
        report.check(
            "Inspector shows the cached overview without chunks for \(availability)",
            InspectorDigestView.displayState(for: summary, availability: availability)
                == .content(overview: overview, chunks: [])
        )
        report.check(
            "Inspector shows the cached timeline without an overview for \(availability)",
            InspectorDigestView.displayState(for: timeline, availability: availability)
                == .content(overview: nil, chunks: [chunk])
        )
    }

    let emptyCaches: [(String, WorkspaceDigestSnapshot?)] = [
        ("no snapshot", nil),
        ("blank overview and no chunks", WorkspaceDigestSnapshot(cwd: "/digest", overview: " \n ")),
    ]
    for (cacheDescription, snapshot) in emptyCaches {
        report.check(
            "Inspector shows an empty state with an available model and \(cacheDescription)",
            InspectorDigestView.displayState(for: snapshot, availability: .available) == .empty
        )
        for (availability, title, detail) in unavailableStates {
            report.check(
                "Inspector explains \(availability) when there is \(cacheDescription)",
                InspectorDigestView.displayState(for: snapshot, availability: availability)
                    == .unavailable(title: title, detail: detail)
            )
        }
    }
}
