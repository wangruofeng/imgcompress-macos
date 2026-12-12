import Foundation

/// 同时约束图片数和估算工作内存；等待期间不持有像素缓冲区。
actor ResourceGate {
    private(set) var maxJobs: Int
    let budget: Int
    var active = 0
    private(set) var peakActive = 0
    var bytes = 0
    private(set) var queue: [(id: UUID, bytes: Int, continuation: CheckedContinuation<Void, Error>)] = []
    init(maxJobs: Int, budget: Int) { self.maxJobs = maxJobs; self.budget = budget }
    func setMaxJobs(_ value: Int) { maxJobs = value; admitWaitingJobs() }
    func resetPeak() { peakActive = active }
    func acquire(_ requested: Int) async throws {
        guard requested <= budget else { throw CompressionError.memoryBudgetExceeded(requested, budget) }
        try Task.checkCancellation()
        if queue.isEmpty && active < maxJobs && requested <= budget - bytes {
            reserve(requested)
            return
        }
        let ticket = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.append((ticket, requested, continuation))
                admitWaitingJobs()
            }
        } onCancel: {
            Task { await self.cancel(ticket) }
        }
        // 获准与取消可能同时发生，此时归还已预留的容量。
        if Task.isCancelled {
            release(requested)
            throw CancellationError()
        }
    }

    private func reserve(_ requested: Int) {
        active += 1
        bytes += requested
        peakActive = max(peakActive, active)
    }

    private func cancel(_ ticket: UUID) {
        guard let index = queue.firstIndex(where: { $0.id == ticket }) else { return }
        queue.remove(at: index).continuation.resume(throwing: CancellationError())
        admitWaitingJobs()
    }

    private func admitWaitingJobs() {
        while active < maxJobs, let first = queue.first, first.bytes <= budget - bytes {
            queue.removeFirst()
            reserve(first.bytes)
            first.continuation.resume()
        }
    }

    func release(_ reserved: Int) {
        active -= 1
        bytes -= reserved
        admitWaitingJobs()
    }
}
