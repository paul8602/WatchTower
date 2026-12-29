import Foundation

enum RecordingLength: Int, CaseIterable {
    case fifteen = 15, thirty = 30, hour = 60
}

struct RecordingSession: Identifiable {
    let id = UUID()
    let deadline: ContinuousClock.Instant

    init(_ length: RecordingLength, now: ContinuousClock.Instant) {
        deadline = now.advanced(by: .seconds(length.rawValue * 60))
    }

    func remaining(at now: ContinuousClock.Instant) -> TimeInterval {
        let parts = now.duration(to: deadline).components
        return max(0, Double(parts.seconds) + Double(parts.attoseconds) / 1e18)
    }
}

// Only scalar values and display names cross the history boundary. App IDs
// (which can be file paths), icons and entire live process lists stay outside.
struct RecordedRankings {
    struct Process: Identifiable {
        let id: ProcessListEntry.ID
        let name: String
        let value: Double
    }

    struct Application {
        let name: String
        let value: Double
        let children: [Process]
    }

    let cpu: [Application]
    let memory: [Application]

    func applications(for tab: MetricTab) -> [Application] {
        switch tab {
        case .cpu: return cpu
        case .memory: return memory
        default: return []
        }
    }

    static func displayName(_ name: String) -> String {
        String((name.split(separator: "/").last ?? "未知").prefix(128))
    }
}

/// Recorded frames never roll up with the system chart. A frame only covers
/// time up to a consecutive frame of the same recording, never across a gap.
final class ProcessHistory {
    struct Frame {
        let session: UUID
        let time: Date
        var end: Date
        let rankings: RecordedRankings
    }

    // Allow extra foreground ticks on window changes. Keep a hard bound even
    // when rapid UI requests or clock changes generate unusual sample rates.
    static let capacity = 4096
    private var frames: [Frame] = []
    private var lastTick: Date?
    private var lastCadence: TimeInterval = 0
    private(set) var spans: [ClosedRange<Date>] = []
    var count: Int { frames.count }
    var latest: Frame? { frames.last }
    var oldest: Date? { frames.first?.time }

    func frame(at time: Date) -> Frame? {
        guard let frame = frames.last(where: { $0.time <= time }),
              frame.time == time || time < frame.end else { return nil }
        return frame
    }

    func adjacent(to time: Date, forward: Bool) -> Date? {
        if forward { return frames.first { $0.time > time }?.time }
        return frames.last { $0.time < time }?.time
    }

    func record(at now: Date, session: UUID?, rankings: RecordedRankings?,
                cadence: TimeInterval, discontinuity: Bool) {
        if let lastTick, now < lastTick { clear() }
        defer { lastTick = now; lastCadence = cadence }
        let cutoff = now.addingTimeInterval(-HistoryStore.retention)
        while let first = frames.first, first.time <= cutoff { frames.removeFirst() }
        if let session, let rankings {
            if frames.count == Self.capacity { frames.removeFirst() }
            let connected = !discontinuity && frames.last?.session == session &&
                frames.last?.time == lastTick && lastTick.map {
                    now.timeIntervalSince($0) <= max(lastCadence, cadence) * 1.6
                } == true
            if connected {
                frames[frames.count - 1].end = now
                spans[spans.count - 1] = spans[spans.count - 1].lowerBound...now
            } else {
                spans.append(now...now)
            }
            frames.append(Frame(session: session, time: now, end: now, rankings: rankings))
        }
        if let first = frames.first {
            while let span = spans.first, span.upperBound < first.time { spans.removeFirst() }
            if let span = spans.first, span.lowerBound < first.time { spans[0] = first.time...span.upperBound }
        } else {
            spans.removeAll()
        }
    }

    func clear() {
        frames.removeAll()
        spans.removeAll()
        lastTick = nil
    }
}

/// A missing PID is meaningful only when it was requested and enumeration succeeded.
struct ProcessComparisons {
    let requested: Set<pid_t>
    let rows: [pid_t: ProcessListEntry]
    let available: Bool

    enum Match {
        case pending, unreadable, missing, replaced, found(ProcessListEntry)

        static func resolve(_ target: ProcessListEntry.ID, row: ProcessListEntry?) -> Self {
            guard let row, row.pid == target.pid else { return .missing }
            guard let started = row.started, let expected = target.started,
                  started > 0, expected > 0 else { return .unreadable }
            return started == expected ? .found(row) : .replaced
        }
    }

    func match(_ target: ProcessListEntry.ID) -> Match {
        guard requested.contains(target.pid) else { return .pending }
        guard available else { return .unreadable }
        return .resolve(target, row: rows[target.pid])
    }
}
