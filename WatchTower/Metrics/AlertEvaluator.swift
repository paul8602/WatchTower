import Foundation

/// An in-flight sample may still update trends, but cannot start a new rule's clock.
struct RuleRevision: Equatable {
    var cpu = 0
    var memory = 0
    var notifications = 0
}

struct PeakWindow {
    // Decreasing candidates let an old peak roll off even during a multi-hour incident.
    private var values: [(Date, Double)] = []
    var highest: Double? { values.first?.1 }

    mutating func add(_ value: Double, at time: Date) {
        while let last = values.last, last.1 <= value { values.removeLast() }
        values.append((time, value))
    }

    mutating func trim(before cutoff: Date) {
        while let first = values.first, first.0 < cutoff { values.removeFirst() }
    }
}

struct AlertAction {
    let tab: MetricTab
    enum Change {
        case begin(Date, PeakWindow)
        case high(Double)
        case end
        case interrupted
    }
    let change: Change
    var capture = false
    var notify = false
}

/// This value is copied to the sampling queue. No preferences, UI, notifications
/// or process lists are mutated until the main actor accepts the result.
struct AlertEvaluator {
    private(set) var rules = AlertRules()
    private(set) var revision = RuleRevision()
    private var enabled = false
    private var last: Date?
    private var cpuStart: SampleTime?
    private var pendingPeaks = PeakWindow()
    private var belowSince: TimeInterval?
    private var cpuActive = false
    private var memoryActive = false
    private var cpuLastHigh: Date?
    private var memoryLastHigh: Date?
    private var needsDelta = false
    private var reminderAfter: Int?
    private var canNotifyCPU = false

    mutating func configure(_ new: AlertRules, notifications: Bool) {
        guard new.validationError == nil else { return }
        if !rules.sameCPU(as: new) {
            revision.cpu += 1
            belowSince = nil
            if !cpuActive { resetTimer() }
        }
        if rules.pressure != new.pressure { revision.memory += 1 }
        if enabled != notifications {
            revision.notifications += 1
            canNotifyCPU = false
            reminderAfter = nil
        }
        rules = new
        enabled = notifications
    }

    private mutating func resetTimer() {
        cpuStart = nil
        pendingPeaks = PeakWindow()
        belowSince = nil
        needsDelta = false
        canNotifyCPU = false
    }

    mutating func evaluate(_ frame: MetricsSnapshot, sampledUnder revision: RuleRevision,
                           maxGap: TimeInterval) -> [AlertAction] {
        let now = frame.timestamp
        let interval = last.map { now.timeIntervalSince($0) }
        let cutoff = now.addingTimeInterval(-HistoryStore.retention)
        if (interval ?? 0) < 0 || (cpuActive && (cpuLastHigh ?? now) < cutoff) {
            cpuActive = false
            reminderAfter = nil
            resetTimer()
        }
        if (interval ?? 0) < 0 || (memoryLastHigh ?? now) < cutoff { memoryActive = false }
        let interrupted = frame.startsNewSeries || (interval ?? 0) > maxGap
        if interrupted { resetTimer() }
        last = now
        var actions: [AlertAction] = []
        let eligible = enabled && revision.notifications == self.revision.notifications
        // Use monotonic duration for rules. Wall time is for chart placement
        // and retention. Standalone timeline replays can supply dates alone.
        let tick = SampleTime(date: now, uptime: frame.sampleUptime ?? now.timeIntervalSinceReferenceDate)
        if revision.cpu == self.revision.cpu,
           let action = cpu(frame.cpu.totalPercent, at: tick, eligible: eligible) {
            actions.append(action)
        }
        if revision.memory == self.revision.memory,
           let action = memory(frame.memory.pressure, at: now, eligible: eligible) {
            actions.append(action)
        }
        return actions
    }

    private mutating func cpu(_ value: Double?, at now: SampleTime, eligible: Bool) -> AlertAction? {
        guard let value, (0...100).contains(value) else {
            resetTimer()
            return cpuActive ? AlertAction(tab: .cpu, change: .interrupted) : nil
        }
        guard value >= Double(rules.cpuPercent) else {
            if !cpuActive { resetTimer(); return nil }
            // Require two seconds of confirmed low readings to avoid flapping.
            cpuStart = nil
            needsDelta = false
            if belowSince == nil { belowSince = now.uptime }
            guard let belowSince, now.uptime - belowSince >= 2 else {
                return AlertAction(tab: .cpu, change: .interrupted)
            }
            cpuActive = false
            reminderAfter = nil
            resetTimer()
            return AlertAction(tab: .cpu, change: .end)
        }
        belowSince = nil
        cpuLastHigh = now.date
        if cpuStart == nil {
            cpuStart = now
            canNotifyCPU = eligible
        }
        guard let start = cpuStart else { return nil }
        let elapsed = now.uptime - start.uptime
        let change: AlertAction.Change
        let capture: Bool
        if !cpuActive {
            pendingPeaks.add(value, at: now.date)
            pendingPeaks.trim(before: now.date.addingTimeInterval(-HistoryStore.retention))
            guard elapsed >= Double(rules.recordSeconds) else { return nil }
            change = .begin(start.date, pendingPeaks)
            pendingPeaks = PeakWindow()
            cpuActive = true
            reminderAfter = canNotifyCPU && eligible ? rules.notifySeconds : nil
            capture = true
            needsDelta = true
        } else {
            change = .high(value)
            capture = needsDelta
            needsDelta = false
        }
        var action = AlertAction(tab: .cpu, change: change, capture: capture)
        if let seconds = reminderAfter, elapsed >= Double(seconds) {
            action.notify = eligible
            reminderAfter = nil
        }
        return action
    }

    mutating func receivedCPUCount(_ state: SampleState) {
        if state != .collecting { needsDelta = false }
    }

    private mutating func memory(_ level: MemoryPressure?, at now: Date, eligible: Bool) -> AlertAction? {
        guard let level else {
            return memoryActive ? AlertAction(tab: .memory, change: .interrupted) : nil
        }
        guard rules.pressure.includes(level) else {
            guard memoryActive else { return nil }
            memoryActive = false
            return AlertAction(tab: .memory, change: .end)
        }
        let value = Double(level.rawValue)
        memoryLastHigh = now
        if memoryActive { return AlertAction(tab: .memory, change: .high(value)) }
        memoryActive = true
        var peaks = PeakWindow()
        peaks.add(value, at: now)
        return AlertAction(tab: .memory, change: .begin(now, peaks), capture: true, notify: eligible)
    }
}
