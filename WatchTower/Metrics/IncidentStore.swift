import Foundation

struct IncidentRanking {
    struct Row: Equatable {
        let name: String
        let cpuPercent: Double?
        let residentBytes: UInt64?
    }
    let time: Date
    let rows: [Row]

    init?(tab: MetricTab, snapshot: MetricsSnapshot) {
        let cpu = tab == .cpu
        let processes = cpu ? snapshot.cpu.topProcesses : snapshot.memory.topProcesses
        guard !cpu || snapshot.cpu.processState == .ready else { return nil }
        // Never retain ProcessMetric. Both its identifier and its icon can reveal a path.
        let ranked = processes.compactMap { process -> Row? in
            let name = String(process.name.split(separator: "/").last ?? "未知应用")
            if cpu {
                guard let percent = process.cpuPercent, percent.isFinite, percent > 0 else { return nil }
                return Row(name: name, cpuPercent: percent, residentBytes: nil)
            }
            guard process.memoryBytes > 0 else { return nil }
            return Row(name: name, cpuPercent: nil, residentBytes: process.memoryBytes)
        }
        guard !ranked.isEmpty else { return nil }
        time = snapshot.timestamp
        rows = Array(ranked.prefix(5))
    }
}

struct Incident: Identifiable {
    let id = UUID()
    let tab: MetricTab
    let rule: AlertRules
    // Ranges contain confirmed high readings only. The session can have a
    // single incident on either side of an unknown reading or sleep interval.
    var spans: [ClosedRange<Date>]
    var start: Date { spans[0].lowerBound }
    var lastHigh: Date { spans[spans.count - 1].upperBound }
    var peaks: PeakWindow
    var active = true
    var interrupted = false
    var clipped = false
    var ranking: IncidentRanking?

    var peakLabel: String {
        guard let value = peaks.highest else { return "未知" }
        if tab == .cpu { return ByteFormat.percent(value) }
        return MemoryPressure(rawValue: Int32(value))?.title ?? "未知"
    }

    var ruleLabel: String {
        if tab == .memory { return "内存压力 · " + rule.pressure.title }
        return "CPU ≥ \(rule.cpuPercent)% · \(rule.recordSeconds) 秒记录 · \(rule.notifySeconds) 秒提醒"
    }

    func contains(_ time: Date) -> Bool {
        spans.contains { $0.contains(time) }
    }

    mutating func trim(before cutoff: Date) {
        guard start < cutoff else { return }
        // The store removes fully expired incidents before calling trim.
        spans.removeAll { $0.upperBound < cutoff }
        if start < cutoff { spans[0] = cutoff...spans[0].upperBound }
        clipped = true
        peaks.trim(before: cutoff)
        if let ranking, ranking.time < cutoff { self.ranking = nil }
    }

    mutating func record(_ value: Double, at now: Date, discontinuity: Bool) {
        if interrupted || discontinuity {
            spans.append(now...now)
        } else {
            let index = spans.count - 1
            spans[index] = spans[index].lowerBound...now
        }
        peaks.add(value, at: now)
        interrupted = false
    }
}

struct IncidentNotice: Equatable {
    let id: UUID
    let tab: MetricTab
    let time: Date
}

final class IncidentStore {
    private(set) var events: [Incident] = []

    func events(for tab: MetricTab) -> [Incident] {
        events.filter { $0.tab == tab }
    }

    func clear() { events.removeAll() }

    func apply(_ actions: [AlertAction], frame: MetricsSnapshot, rules: AlertRules,
               maxGap: TimeInterval) -> [IncidentNotice] {
        let now = frame.timestamp
        let cutoff = now.addingTimeInterval(-HistoryStore.retention)
        events.removeAll { $0.lastHigh < cutoff }
        for i in events.indices where events[i].start < cutoff { events[i].trim(before: cutoff) }

        var notices: [IncidentNotice] = []
        for action in actions {
            if case let .begin(start, peaks) = action.change {
                events.append(Incident(tab: action.tab, rule: rules, spans: [start...now], peaks: peaks))
            }
            guard let i = events.lastIndex(where: { $0.tab == action.tab && $0.active }) else { continue }
            switch action.change {
            case .begin:
                events[i].trim(before: cutoff)
            case .high(let value):
                let gap = frame.startsNewSeries || now.timeIntervalSince(events[i].lastHigh) > maxGap
                events[i].record(value, at: now, discontinuity: gap)
            case .end:
                events[i].active = false
                events[i].interrupted = false
            case .interrupted:
                events[i].interrupted = true
            }
            if action.capture && events[i].ranking == nil {
                events[i].ranking = IncidentRanking(tab: action.tab, snapshot: frame)
            }
            if action.notify {
                notices.append(IncidentNotice(id: events[i].id, tab: action.tab, time: now))
            }
        }
        return notices
    }
}
