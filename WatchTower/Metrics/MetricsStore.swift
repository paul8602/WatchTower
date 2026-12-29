import AppKit
import Combine
import Foundation

@MainActor
final class MetricsStore: ObservableObject {
    @Published private(set) var snapshot = MetricsSnapshot.empty
    private(set) var sampleSequence: UInt64 = 0
    @Published private(set) var recording: RecordingSession?
    let processHistory = ProcessHistory()
    private let continuousNow: () -> ContinuousClock.Instant
    private var expiration: Task<Void, Never>?
    let history = HistoryStore()
    let incidents = IncidentStore()
    var onNotice: ((IncidentNotice) -> Void)?
    private var evaluator = AlertEvaluator()
    private var maxGap: TimeInterval { max(10, schedule.cadence * 2.5) }

    func configureAlerts(_ rules: AlertRules, notifications: Bool) {
        evaluator.configure(rules, notifications: notifications)
    }
    var cpuHistory: [HistoryPoint] { history.timeline(for: .cpu).points }
    var memoryHistory: [HistoryPoint] { history.timeline(for: .memory).points }
    var networkHistory: [HistoryPoint] { history.timeline(for: .network).points }
    var diskHistory: [HistoryPoint] { history.timeline(for: .disk).points }
    var gpuHistory: [HistoryPoint] { history.timeline(for: .gpu).points }

    private let sampler: MetricsSampler
    private let queue = DispatchQueue(label: "app.watchtower.sampler", qos: .utility)
    private var timer: Timer?
    private var schedule = SamplingSchedule()
    private var observers: Set<AnyCancellable> = []
    private var generation = 0
    private var sampling = false
    private var scheduled = false
    private var pending = false
    private var captures: [(MetricsSnapshot) -> Void] = []
    private var warmingCapture = false
    private var capturing = false

    init(sampler: MetricsSampler = MetricsSampler(),
         continuousNow: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.sampler = sampler
        self.continuousNow = continuousNow
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in
                Task { @MainActor in self?.didWake() }
            }.store(in: &observers)
        center.publisher(for: NSWorkspace.didMountNotification)
            .merge(with: center.publisher(for: NSWorkspace.didUnmountNotification))
            .sink { [weak self] _ in
                Task { @MainActor in self?.volumesChanged() }
            }.store(in: &observers)
    }

    deinit {
        timer?.invalidate()
        expiration?.cancel()
    }

    func startRecording(_ length: RecordingLength) {
        expireIfNeeded()
        guard recording == nil else { return }
        let session = RecordingSession(length, now: continuousNow())
        schedule.recording = true
        recording = session
        // One deadline, no polling or separate process-sampling timer.
        expiration = Task { [weak self] in
            try? await Task.sleep(until: session.deadline, clock: .continuous)
            guard !Task.isCancelled, self?.recording?.id == session.id else { return }
            self?.expireIfNeeded()
        }
        requestSample()
    }

    func stopRecording() {
        guard recording != nil else { return }
        expiration?.cancel()
        expiration = nil
        schedule.recording = false
        if !schedule.demand.processes && captures.isEmpty {
            queue.async { [sampler] in sampler.pauseProcesses() }
        }
        recording = nil
    }

    private func expireIfNeeded() {
        if let recording, continuousNow() >= recording.deadline { stopRecording() }
    }

    func didWake() {
        expireIfNeeded()
        generation += 1
        warmingCapture = false
        queue.async { [sampler] in sampler.resetBaseline() }
        requestSample()
    }

    func volumesChanged() {
        guard schedule.demand.volumes else { return }
        queue.async { [sampler] in sampler.invalidateVolumes() }
        requestSample()
    }

    func start(interval: TimeInterval) {
        let first = timer == nil
        schedule.interval = interval
        configureTimer()
        if first { requestSample() }
    }

    func updateConsumer(id: UUID, tab: MetricTab?, compact: Bool) {
        updateConsumer(id: id, consumer: tab.map { .page($0, compact: compact) })
    }

    func updateConsumer(id: UUID, consumer: SamplingConsumer?) {
        let old = schedule.demand
        guard schedule.update(id: id, consumer: consumer) else { return }
        let next = schedule.demand
        if old.processes && !next.processes && captures.isEmpty {
            queue.async { [sampler] in sampler.pauseProcesses() }
        }
        if old.volumes != next.volumes {
            queue.async { [sampler] in sampler.invalidateVolumes() }
        }
        guard timer != nil else { return }
        configureTimer()
        // Scrubbing through a recording changes the target PIDs frequently.
        // Read them on the next ordinary tick instead of scanning per pixel.
        if case .compare = consumer { return }
        if consumer != nil { requestSample() }
    }

    /// A burst of events shares one ranking. After a pause CPU needs one more
    /// scheduled tick. Never run a separate polling loop to warm it up.
    func requestProcessSnapshot(_ completion: @escaping (MetricsSnapshot) -> Void) {
        captures.append(completion)
        if !capturing && !warmingCapture { requestSample() }
    }

    private func configureTimer() {
        let period = schedule.cadence
        guard timer?.timeInterval != period else { return }
        timer?.invalidate()
        let background = schedule.isBackground
        let next = Timer(fire: Date(timeIntervalSinceNow: period), interval: period, repeats: true) { [weak self] timer in
            // After a coalesced background wake, allow a full quiet interval.
            // Keep the foreground anchored to the selected refresh cadence.
            if background { timer.fireDate = Date(timeIntervalSinceNow: period) }
            MainActor.assumeIsolated { self?.requestSample() }
        }
        next.tolerance = background ? min(period * 0.15, 0.5) : 0.05
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    // Collect changes made by several windows in one main-loop turn. While
    // sampling, retain only one follow-up and read its demand at dispatch time.
    private func requestSample() {
        guard timer != nil else { return }
        if sampling {
            pending = true
            return
        }
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in self?.beginSample() }
    }

    private func beginSample() {
        scheduled = false
        guard timer != nil else { return }
        expireIfNeeded()
        sampling = true
        sampleSequence += 1
        let sequence = sampleSequence
        let sessionID = recording?.id
        let startedIn = generation
        var demand = schedule.demand
        demand.capture = !captures.isEmpty
        capturing = demand.capture
        let request = demand
        queue.async { [weak self, sampler, evaluator, maxGap] in
            var next = evaluator
            var effects: [AlertAction] = []
            let snapshot = sampler.sample(demand: request) { frame in
                effects = next.evaluate(frame, sampledUnder: evaluator.revision, maxGap: maxGap)
                return effects.contains(where: \.capture)
            }
            let result = (next, effects)
            DispatchQueue.main.async { [weak self] in
                self?.finishSample(snapshot, startedIn: startedIn, sequence: sequence,
                                   sessionID: sessionID, result: result)
            }
        }
    }

    private func finishSample(_ snapshot: MetricsSnapshot, startedIn: Int,
                              sequence: UInt64, sessionID: UUID?, result: (AlertEvaluator, [AlertAction])) {
        defer {
            sampling = false
            capturing = false
            if pending {
                pending = false
                requestSample()
            }
        }
        guard startedIn == generation else { return }
        expireIfNeeded()
        var callbacks: [(MetricsSnapshot) -> Void] = []
        if capturing {
            if !warmingCapture && snapshot.cpu.processState == .collecting {
                warmingCapture = true
            } else {
                warmingCapture = false
                callbacks = captures
                captures.removeAll()
                if !schedule.demand.processes {
                    queue.async { [sampler] in sampler.pauseProcesses() }
                }
            }
        }
        capturing = false
        var visible = snapshot
        visible.sequence = sequence
        visible.recorded = nil
        let demand = schedule.demand
        if !demand.allProcesses { visible.allProcesses = nil }
        if demand.comparisonPIDs.isEmpty { visible.comparisons = nil }
        if demand.cpuRows == 0 {
            visible.cpu.topProcesses = []
            visible.cpu.processState = .collecting
        }
        if demand.memoryRows == 0 {
            visible.memory.topProcesses = []
            visible.memory.processState = .collecting
        }
        if !demand.volumes { visible.disk.volumes = [] }
        commit(visible, source: snapshot, evaluated: result, sessionID: sessionID)
        for callback in callbacks { callback(snapshot) }
    }

    func apply(_ snapshot: MetricsSnapshot) {
        expireIfNeeded()
        var visible = snapshot
        visible.recorded = nil
        commit(visible, source: snapshot, evaluated: nil, sessionID: recording?.id)
    }

    private func commit(_ snapshot: MetricsSnapshot, source frame: MetricsSnapshot,
                        evaluated: (AlertEvaluator, [AlertAction])?, sessionID: UUID?) {
        processHistory.record(at: frame.timestamp, session: sessionID == recording?.id ? sessionID : nil,
                              rankings: frame.recorded, cadence: schedule.cadence, discontinuity: frame.startsNewSeries)
        if let previous = history.lastDate, previous > snapshot.timestamp { incidents.clear() }
        history.record(snapshot, maxGap: maxGap)
        let actions: [AlertAction]
        if let (next, effects) = evaluated, next.revision == evaluator.revision {
            evaluator = next
            actions = effects
        } else {
            // Only unaffected rules may consume a sample predating a settings change.
            let revision = evaluated?.0.revision ?? evaluator.revision
            actions = evaluator.evaluate(frame, sampledUnder: revision, maxGap: maxGap)
        }
        if actions.contains(where: { $0.tab == .cpu && $0.capture }) {
            evaluator.receivedCPUCount(frame.cpu.processState)
        }
        let notices = incidents.apply(actions, frame: frame, rules: evaluator.rules, maxGap: maxGap)
        self.snapshot = snapshot
        for notice in notices { onNotice?(notice) }
    }

    func shutdown() {
        generation += 1
        timer?.invalidate()
        timer = nil
        observers.removeAll()
        pending = false
        captures.removeAll()
        warmingCapture = false
        stopRecording()
        processHistory.clear()
        history.clear()
        incidents.clear()
        evaluator = AlertEvaluator()
        onNotice = nil
        snapshot = .empty
        queue.async { [sampler] in sampler.resetBaseline() }
    }
}
