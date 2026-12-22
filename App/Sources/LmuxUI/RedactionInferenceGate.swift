import Foundation

/// Serializes Layer 2 calls with fail-fast busy rejection, per-call deadline, and prompt cancellation.
actor RedactionInferenceGate {
    private struct ActiveCall {
        let id: UUID
        let workTask: Task<Void, Never>
        let deadlineTask: Task<Void, Never>
        var reply: CheckedContinuation<[SemanticRedactionSpan], Error>?
    }

    private var active: ActiveCall?

    func run(timeout: Duration,
             _ operation: @escaping @Sendable () async throws -> [SemanticRedactionSpan]) async throws -> [SemanticRedactionSpan] {
        try Task.checkCancellation()
        guard active == nil else {
            throw InspectorSemanticRedactionError.failed("busy")
        }
        let id = UUID()
        let spans = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (reply: CheckedContinuation<[SemanticRedactionSpan], Error>) in
                guard !Task.isCancelled else {
                    reply.resume(throwing: CancellationError())
                    return
                }
                let workTask = Task(priority: .utility) {
                    let result: Result<[SemanticRedactionSpan], Error>
                    do {
                        try Task.checkCancellation()
                        result = .success(try await operation())
                    } catch {
                        result = .failure(error)
                    }
                    self.finish(id, result: result)
                }
                let deadlineTask = Task(priority: .utility) {
                    do {
                        try await Task.sleep(for: timeout)
                        self.cancel(id, error: InspectorSemanticRedactionError.timeout)
                    } catch {
                        // Finished or cancelled before deadline.
                    }
                }
                active = ActiveCall(id: id, workTask: workTask, deadlineTask: deadlineTask, reply: reply)
            }
        } onCancel: {
            Task { await self.cancel(id, error: CancellationError()) }
        }
        try Task.checkCancellation()
        return spans
    }

    private func finish(_ id: UUID, result: Result<[SemanticRedactionSpan], Error>) {
        guard let call = active, call.id == id else { return }
        active = nil
        call.deadlineTask.cancel()
        call.reply?.resume(with: result)
    }

    private func cancel(_ id: UUID, error: Error) {
        guard let call = active, call.id == id, let reply = call.reply else { return }
        active?.reply = nil
        call.deadlineTask.cancel()
        call.workTask.cancel()
        reply.resume(throwing: error)
    }
}
