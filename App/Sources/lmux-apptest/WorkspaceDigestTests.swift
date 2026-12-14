// @feature: ask-context-ai-digest.feature

import Foundation
import LmuxSessions
@testable import LmuxUI

@MainActor
func runWorkspaceDigest() async -> Int32 {
    let report = Report()
    report.section = "workspace-digest"
    runDigestTextChecks(report)
    await runUnavailableModelChecks(report)
    await runDigestDeadlineChecks(report)
    await runDigestHistoryChecks(report)
    await runWorkspaceDigestCoordinatorChecks(report)
    runWorkspaceDigestViewChecks(report)
    await runWorkspaceDigestAskChecks(report)
    await runAskRewindMetadataChecks(report)
    await runWorkspaceDigestAskCardChecks(report)
    await runWorkspaceDigestRuntimeChecks(report)
    await runWorkspaceDigestCLIChecks(report)
    await runMountedWorkspaceDigestChecks(report)
    print("workspace-digest summary: \(report.passed) passed, \(report.failed) failed")
    return report.failed == 0 ? 0 : 1
}

@MainActor
private func runDigestTextChecks(_ report: Report) {
    let promptHead = String(repeating: "始", count: 120)
    let promptTail = String(repeating: "末", count: 60)
    let replyHead = String(repeating: "🧑🏻‍💻", count: 180)
    let replyTail = String(repeating: "解", count: 120)
    let turn = DigestTurnInput(
        turn: 1, prompt: promptHead + "PROMPT MIDDLE" + promptTail,
        reply: replyHead + "REPLY MIDDLE" + replyTail, timestamp: nil
    )
    let prompt = DigestTextProcessor.formatTurnsPrompt([turn])
    report.check("chunk prompt preserves the first 120 and last 60 characters of a long prompt",
                 prompt.contains(promptHead) && prompt.contains(promptTail) && !prompt.contains("PROMPT MIDDLE"))
    report.check("chunk prompt preserves the first 180 and last 120 characters of a long reply",
                 prompt.contains(replyHead) && prompt.contains(replyTail) && !prompt.contains("REPLY MIDDLE"))
    let short = String(repeating: "中", count: 180)
    let shortTurn = DigestTurnInput(turn: 2, prompt: short, reply: "一段簡短回覆", timestamp: nil)
    let shortPrompt = DigestTextProcessor.formatTurnsPrompt([shortTurn])
    report.check("chunk prompt preserves input at or under its character limit",
                 shortPrompt.contains(short) && shortPrompt.contains(shortTurn.reply))

    let raw = " \u{7}\"整理索引查詢。補齊行為測試！不應送出這句。\"\n"
    report.check("sanitizer removes outer quotes and controls and keeps only two sentences",
                 DigestTextProcessor.sanitize(raw, maxSentences: 2) == "整理索引查詢。補齊行為測試！")
    let invalid = ["", "短句。", "}", "} output", "\"summary\":", "\"summary\": \"這是錯誤的格式\"", "{\"summary\":\"這是錯誤的格式\"}"]
    report.check("sanitizer rejects empty, short, and JSON-shaped output",
                 invalid.allSatisfy { DigestTextProcessor.sanitize($0, maxSentences: 2) == nil })

    let timestamp = Date(timeIntervalSince1970: 10_000)
    let chunks = (0..<100).map { offset in
        let end = timestamp.addingTimeInterval(Double(offset))
        return WorkspaceDigestChunk(id: Int64(offset), sessionID: "fixture", cwd: "/digest",
                                    startTurn: offset, endTurn: offset, startTimestamp: end, endTimestamp: end,
                                    summary: "Chunk-\(offset)-end", createdAt: end)
    }
    let inputs = DigestTextProcessor.overviewInputChunks(chunks)
    let overview = DigestTextProcessor.formatOverviewPrompt(chunks)
    let inputIDs = Set(inputs.map(\.id))
    report.check("overview prompt includes only a bounded set of the latest chunks in time order",
                 !inputs.isEmpty && inputs.count < chunks.count && inputs == Array(chunks.suffix(inputs.count))
                    && chunks.allSatisfy { overview.contains($0.summary) == inputIDs.contains($0.id) })
    let window: TimeInterval = 3 * 60 * 60
    let expiry = inputs.map(\.endTimestamp).min()?.addingTimeInterval(window)
    report.check("overview input expiry follows the earliest chunk sent to the model",
                 expiry == chunks[chunks.count - inputs.count].endTimestamp.addingTimeInterval(window)
                    && expiry != timestamp.addingTimeInterval(window))
}

// @scenario: 本機模型不可用、逾時或輸出異常時背景整理安全跳過寫入
@MainActor
private func runUnavailableModelChecks(_ report: Report) async {
    let model = UnavailableDigestModel()
    report.check("unavailable model reports unsupported OS", model.availability == .unsupportedOS)
    do {
        _ = try await model.summarizeChunk(turns: [])
        report.check("unavailable model rejects chunk inference", false)
    } catch {
        report.check("unavailable model rejects chunk inference", true)
    }
    do {
        _ = try await model.summarizeOverview(chunks: [])
        report.check("unavailable model rejects overview inference", false)
    } catch {
        report.check("unavailable model rejects overview inference", true)
    }
}

@MainActor
private final class DigestTestGate {
    private(set) var started = false
    private(set) var receivedCancellation = false
    private var open = false
    private var waiter: CheckedContinuation<Void, Never>?

    func wait() async {
        started = true
        if !open {
            await withCheckedContinuation { waiter = $0 }
        }
    }

    func waitForDeadline() async throws {
        if started {
            try await Task.sleep(for: .seconds(60))
        } else {
            await wait()
        }
    }

    func completeInference() async -> String {
        await wait()
        receivedCancellation = Task.isCancelled
        return "Late response"
    }

    func release() {
        open = true
        waiter?.resume()
        waiter = nil
    }
}

@MainActor
private func runDigestDeadlineChecks(_ report: Report) async {
    let deadline = DigestTestGate()
    let inference = DigestTestGate()
    let slot = DigestInferenceSlot { try await deadline.waitForDeadline() }
    defer {
        deadline.release()
        inference.release()
    }

    var firstOutcome: Result<String, Error>?
    let first = Task {
        do {
            firstOutcome = .success(try await slot.run { await inference.completeInference() })
        } catch {
            firstOutcome = .failure(error)
        }
    }
    defer { first.cancel() }
    let started = await waitFor { inference.started && deadline.started }
    guard started else {
        report.check("mock inference and injected deadline start", false)
        return
    }
    deadline.release()
    let timedOut = await waitFor { firstOutcome != nil }
    report.check("caller sees timeout before the uncooperative model exits",
                 timedOut && digestError(firstOutcome) == .timedOut)

    var secondOutcome: Result<String, Error>?
    let second = Task {
        do {
            secondOutcome = .success(try await slot.run { "Unexpected inference" })
        } catch {
            secondOutcome = .failure(error)
        }
    }
    defer { second.cancel() }
    let rejected = await waitFor { secondOutcome != nil }
    report.check("a second call cannot start inference while the timed-out model is still running",
                 rejected && digestError(secondOutcome) == .busy)

    inference.release()
    var nextResponse: String?
    let next = Task {
        for _ in 0..<120 where !Task.isCancelled {
            nextResponse = try? await slot.run { "Fresh response" }
            if nextResponse != nil { return }
            await sleepMs(25)
        }
    }
    defer { next.cancel() }
    let recovered = await waitFor { nextResponse != nil }
    report.check("the timed-out inference was asked to cancel", inference.receivedCancellation)
    report.check("the late response cannot replace the timeout", digestError(firstOutcome) == .timedOut)
    report.check("another caller can use the slot after the original model exits",
                 recovered && nextResponse == "Fresh response")
}

private func digestError(_ result: Result<String, Error>?) -> DigestInferenceError? {
    guard case .failure(let error) = result else { return nil }
    return error as? DigestInferenceError
}
