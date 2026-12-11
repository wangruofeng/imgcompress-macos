import Foundation

/// 同时约束图片数和估算工作内存；等待期间不持有像素缓冲区。
actor ResourceGate {
    private(set) var maxJobs: Int
    let budget: Int
    var active = 0
    private(set) var peakActive = 0
    var bytes = 0
    var queue: [UUID] = []
    init(maxJobs: Int, budget: Int) { self.maxJobs = maxJobs; self.budget = budget }
    func setMaxJobs(_ value: Int) { maxJobs = value }
    func resetPeak() { peakActive = active }
    func acquire(_ requested: Int) async throws {
        guard requested <= budget else { throw CompressionError.memoryBudgetExceeded(requested, budget) }
        let ticket = UUID()
        queue.append(ticket)
        do {
            while true {
                try Task.checkCancellation()
                if queue.first == ticket && active < maxJobs && bytes + requested <= budget {
                    queue.removeFirst(); active += 1; bytes += requested
                    peakActive = max(peakActive, active)
                    return
                }
                // 有限批次的轻量等待；不占据线程，不启动无限工作任务。
                try await Task.sleep(for: .milliseconds(10))
            }
        } catch {
            queue.removeAll { $0 == ticket }
            throw error
        }
    }
    func release(_ reserved: Int) { active -= 1; bytes -= reserved }
}
