import Foundation

/// A reading covers [date, end). A just-arrived sample is valid at its timestamp.
struct HistoryPoint: Identifiable, Equatable {
    var date: Date
    var end: Date
    let value: Double
    let segment: Int
    var peak: Double?
    var id: Date { date }
    var isSummary: Bool { peak != nil }

    func contains(_ time: Date) -> Bool {
        time == date || (date < time && time < end)
    }
}

struct HistoryTimeline {
    let sessionStart: Date
    let now: Date
    let points: [HistoryPoint]
    var cutoff: Date { now.addingTimeInterval(-HistoryStore.retention) }

    // Use the same time axis across metrics, including a metric that hasn't
    // produced its first valid reading yet. Leave room for a brand new session.
    func windowStart(span: TimeInterval) -> Date {
        let fitted = min(sessionStart, now.addingTimeInterval(-60))
        return max(fitted, cutoff, now.addingTimeInterval(-span))
    }

    func reading(at date: Date) -> HistoryPoint? {
        guard cutoff <= date, date <= now else { return nil }
        return points.last { $0.date <= date }.flatMap { $0.contains(date) ? $0 : nil }
    }
}

/// Store a copy of the selected value so a refresh or rollup cannot change it.
struct HistorySelection: Equatable {
    let time: Date
    let point: HistoryPoint?

    init(time: Date, in timeline: HistoryTimeline) {
        self.time = time
        point = timeline.reading(at: time)
    }
}

/// No process names, icons, paths, snapshots or persistent storage.
final class HistoryStore {
    static let retention: TimeInterval = 3600
    static let detail: TimeInterval = 900

    private let series = Dictionary(uniqueKeysWithValues: MetricTab.allCases.map { ($0, Series()) })
    private var sessionStart: Date?
    private(set) var lastDate: Date?

    func record(_ snapshot: MetricsSnapshot, maxGap: TimeInterval = 60) {
        let now = snapshot.timestamp
        if let lastDate, now < lastDate { clear() }
        if sessionStart == nil { sessionStart = now }
        let continuous = !snapshot.startsNewSeries && lastDate.map { now.timeIntervalSince($0) <= maxGap } == true
        for (tab, history) in series {
            let value = snapshot.trendValue(for: tab)
            history.record(value, at: now, previous: continuous ? lastDate : nil)
        }
        lastDate = now
    }

    func timeline(for tab: MetricTab) -> HistoryTimeline {
        let now = lastDate ?? Date()
        return HistoryTimeline(sessionStart: sessionStart ?? now, now: now, points: series[tab]?.points ?? [])
    }

    func clear() {
        sessionStart = nil
        lastDate = nil
        for history in series.values { history.clear() }
    }

    private final class Series {
        var recent: [HistoryPoint] = []
        var minutes: [Minute] = []
        var segment = 0

        var points: [HistoryPoint] {
            guard !minutes.isEmpty else { return recent }
            return minutes.flatMap(\.points) + recent
        }

        func clear() {
            recent.removeAll()
            minutes.removeAll()
            segment = 0
        }

        func record(_ value: Double?, at now: Date, previous: Date?) {
            // A reading is held until the next tick. Never bridge a discontinuity.
            if recent.last?.date == now { recent.removeLast() }
            if let previous, recent.last?.date == previous {
                recent[recent.count - 1].end = now
            } else {
                segment += 1
            }
            if let value, value.isFinite, value >= 0 {
                recent.append(HistoryPoint(date: now, end: now, value: value, segment: segment))
            }
            let cutoff = now.addingTimeInterval(-HistoryStore.retention)
            let split = now.addingTimeInterval(-HistoryStore.detail)
            // Expiration also runs for a metric with no valid samples this tick.
            while let oldest = minutes.first, oldest.end <= cutoff { minutes.removeFirst() }
            minutes.first?.trim(before: cutoff)
            while let first = recent.first, first.date < split {
                let stop = min(first.end, split)
                var cursor = max(cutoff, first.date)
                while cursor < stop {
                    let minute = floor(cursor.timeIntervalSince1970 / 60)
                    let end = Date(timeIntervalSince1970: (minute + 1) * 60)
                    if minutes.last?.end != end { minutes.append(Minute(end: end)) }
                    let boundary = min(stop, end)
                    minutes.last?.add(from: cursor, to: boundary, value: first.value, segment: first.segment)
                    cursor = boundary
                }
                if first.end <= split {
                    recent.removeFirst()
                } else {
                    recent[0].date = split
                }
            }
        }
    }

    /// The oldest minute rolls off a few seconds at a time. Reversible numeric
    /// contributions let its mean and peak expire exactly, including within a gap.
    private final class Minute {
        let end: Date
        private var parts: [HistoryPoint] = []
        private(set) var points: [HistoryPoint] = []

        init(end: Date) { self.end = end }

        func add(from start: Date, to stop: Date, value: Double, segment: Int) {
            if let last = parts.last, last.end == start, last.value == value, last.segment == segment {
                parts[parts.count - 1].end = stop
            } else {
                parts.append(HistoryPoint(date: start, end: stop, value: value, segment: segment))
            }
            summarize()
        }

        func trim(before cutoff: Date) {
            guard let oldest = parts.first, oldest.date < cutoff else { return }
            while let first = parts.first, first.end <= cutoff { parts.removeFirst() }
            if !parts.isEmpty { parts[0].date = max(parts[0].date, cutoff) }
            summarize()
        }

        private func summarize() {
            var weight = 0.0, sum = 0.0, peak = 0.0
            var spans: [HistoryPoint] = []
            for part in parts {
                let duration = part.end.timeIntervalSince(part.date)
                weight += duration
                sum += part.value * duration
                peak = max(peak, part.value)
                if spans.last?.segment == part.segment && spans.last?.end == part.date {
                    spans[spans.count - 1].end = part.end
                } else {
                    spans.append(part)
                }
            }
            // Expose the same minute summary on valid spans only. A missing
            // interval inside the minute remains selectable as a gap.
            points = spans.map {
                HistoryPoint(date: $0.date, end: $0.end, value: sum / weight, segment: $0.segment, peak: peak)
            }
        }
    }
}

extension MetricsSnapshot {
    func trendValue(for tab: MetricTab) -> Double? {
        switch tab {
        case .cpu: return cpu.totalPercent
        case .memory: return memory.usedPercent
        case .gpu: return gpu.utilizationPercent
        case .network:
            guard let down = network.downloadBytesPerSecond, let up = network.uploadBytesPerSecond else { return nil }
            return down + up
        case .disk:
            guard let read = disk.readBytesPerSecond, let write = disk.writeBytesPerSecond else { return nil }
            return read + write
        }
    }
}
