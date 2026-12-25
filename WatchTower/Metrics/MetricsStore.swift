import Combine
import Foundation

@MainActor
final class MetricsStore: ObservableObject {
    @Published private(set) var snapshot = MetricsSnapshot.empty
    @Published private(set) var cpuHistory: [HistoryPoint] = []
    @Published private(set) var memoryHistory: [HistoryPoint] = []
    @Published private(set) var networkHistory: [HistoryPoint] = []
    @Published private(set) var diskHistory: [HistoryPoint] = []
    @Published private(set) var gpuHistory: [HistoryPoint] = []

    private let sampler = MetricsSampler()
    private let queue = DispatchQueue(label: "app.watchtower.sampler", qos: .utility)
    private var timer: Timer?
    private var isSampling = false
    private var interval: TimeInterval = 1
    private var visibleConsumers = 0

    func start(interval: TimeInterval) {
        self.interval = interval
        restartTimer()
        sampleNow()
    }

    func updateInterval(_ interval: TimeInterval) {
        self.interval = interval
        restartTimer()
    }

    func setConsumerVisible(_ visible: Bool) {
        visibleConsumers = max(0, visibleConsumers + (visible ? 1 : -1))
        restartTimer()
    }

    private func restartTimer() {
        timer?.invalidate()
        let effective = visibleConsumers > 0 ? interval : max(interval * 2, 2)
        timer = Timer.scheduledTimer(withTimeInterval: effective, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sampleNow()
            }
        }
        if let timer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func sampleNow() {
        guard !isSampling else { return }
        isSampling = true
        let sampler = self.sampler
        queue.async { [weak self] in
            let snapshot = sampler.sample(processLimit: 12)
            Task { @MainActor in
                self?.apply(snapshot)
                self?.isSampling = false
            }
        }
    }

    private func apply(_ snapshot: MetricsSnapshot) {
        self.snapshot = snapshot
        append(&cpuHistory, snapshot.cpu.totalPercent)
        append(&memoryHistory, snapshot.memory.usedPercent)
        let network = (snapshot.network.downloadBytesPerSecond ?? 0) + (snapshot.network.uploadBytesPerSecond ?? 0)
        append(&networkHistory, network)
        let disk = (snapshot.disk.readBytesPerSecond ?? 0) + (snapshot.disk.writeBytesPerSecond ?? 0)
        append(&diskHistory, disk)
        append(&gpuHistory, snapshot.gpu.utilizationPercent)
    }

    private func append(_ history: inout [HistoryPoint], _ value: Double?) {
        guard let value else { return }
        history.append(HistoryPoint(date: Date(), value: value))
        if history.count > 60 {
            history.removeFirst(history.count - 60)
        }
    }
}
