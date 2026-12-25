import Foundation

final class MetricsSampler: @unchecked Sendable {
    private let memorySampler = MemorySampler()
    private let cpuSampler = CPUSampler()
    private let processSampler = ProcessSampler()
    private let networkSampler = NetworkSampler()
    private let diskSampler = DiskSampler()
    private let gpuSampler = GPUSampler()

    func sample(processLimit: Int) -> MetricsSnapshot {
        var snapshot = MetricsSnapshot()
        snapshot.timestamp = Date()
        snapshot.memory = memorySampler.sample()
        snapshot.cpu = cpuSampler.sample()
        snapshot.network = networkSampler.sample()
        snapshot.disk = diskSampler.sample()
        snapshot.gpu = gpuSampler.sample()

        let processes = processSampler.sample(limit: processLimit)
        snapshot.memory.topProcesses = processes.memory
        snapshot.cpu.topProcesses = processes.cpu
        return snapshot
    }
}
