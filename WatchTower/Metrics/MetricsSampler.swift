import Foundation

/// All access, including invalidation, runs on the store's serial sampling queue.
final class MetricsSampler: @unchecked Sendable {
    typealias LoadReader = (TimeInterval?) -> (cpu: CPUSnapshot, memory: MemorySnapshot)
    private let readLoad: LoadReader
    private let processSampler: ProcessSampler
    private let networkSampler = NetworkSampler()
    private let diskSampler: DiskSampler
    private let gpuSampler = GPUSampler()

    private let clock: () -> SampleTime
    private var previous: SampleTime?

    init(processSampler: ProcessSampler = ProcessSampler(), diskSampler: DiskSampler = DiskSampler(),
         clock: @escaping () -> SampleTime = SampleTime.now,
         readLoad: LoadReader? = nil) {
        self.processSampler = processSampler
        self.diskSampler = diskSampler
        self.clock = clock
        let cpu = CPUSampler(), memory = MemorySampler()
        self.readLoad = readLoad ?? { (cpu.sample(elapsed: $0), memory.sample(elapsed: $0)) }
    }

    func resetBaseline() {
        previous = nil
        pauseProcesses()
        invalidateVolumes()
    }

    func pauseProcesses() { processSampler.reset() }
    func invalidateVolumes() { diskSampler.invalidateVolumes() }

    func sample(demand: SamplingDemand, captureIf: (MetricsSnapshot) -> Bool = { _ in false }) -> MetricsSnapshot {
        let now = clock()
        let elapsed = now.elapsed(since: previous)
        previous = now
        var snapshot = MetricsSnapshot(timestamp: now.date, sampleUptime: now.uptime, startsNewSeries: elapsed == nil)
        (snapshot.cpu, snapshot.memory) = readLoad(elapsed)
        snapshot.network = networkSampler.sample(elapsed: elapsed)
        snapshot.disk = diskSampler.sample(elapsed: elapsed)
        snapshot.gpu = gpuSampler.sample()

        // Make a single scan serve both visible lists and simultaneous incidents.
        var demand = demand
        if captureIf(snapshot) { demand.capture = true }
        if demand.volumes {
            snapshot.disk.volumes = diskSampler.volumes(at: now.uptime)
        }
        if demand.processes {
            let processes = processSampler.sample(demand: demand, elapsed: elapsed)
            snapshot.allProcesses = processes.all
            snapshot.comparisons = processes.comparisons
            snapshot.recorded = processes.recorded
            snapshot.memory.topProcesses = processes.memory
            snapshot.memory.processState = processes.memory.isEmpty ? .unavailable : .ready
            snapshot.cpu.topProcesses = processes.cpu
            snapshot.cpu.processState = processes.cpuState
        } else {
            pauseProcesses()
        }
        return snapshot
    }
}
