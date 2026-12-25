import Foundation

/// Wall time labels the chart. Only monotonic time enters rate calculations.
struct SampleTime {
    let date: Date
    let uptime: TimeInterval

    static func now() -> Self {
        SampleTime(date: Date(), uptime: ProcessInfo.processInfo.systemUptime)
    }

    func elapsed(since previous: Self?) -> TimeInterval? {
        guard let previous else { return nil }
        let seconds = uptime - previous.uptime
        // A discontinuity (sleep or a clock adjustment) starts a new series.
        guard seconds > 0, abs(date.timeIntervalSince(previous.date) - seconds) < 1 else { return nil }
        return seconds
    }
}

enum SampleState {
    case collecting, unavailable, ready

    var emptyRankingLabel: String {
        switch self {
        case .collecting: return "正在采集应用排行"
        case .unavailable: return "无法读取进程信息"
        case .ready: return "暂无可显示的应用"
        }
    }

    var placeholder: String {
        switch self {
        case .collecting: return "采集中"
        case .unavailable: return "不可用"
        case .ready: return "--"
        }
    }
}

/// Input/output counts for one source, never sums across changing source sets.
struct Counters {
    let input: UInt64
    let output: UInt64

    func delta(since old: Self) -> Self? {
        guard input >= old.input, output >= old.output else { return nil }
        return Counters(input: input - old.input, output: output - old.output)
    }
}

struct Rates {
    let input: Double
    let output: Double
}

struct RateTracker<Key: Hashable> {
    private var previous: [Key: Counters] = [:]

    mutating func update(_ current: [Key: Counters], elapsed: TimeInterval?) -> (state: SampleState, rates: [Key: Rates], total: Rates?) {
        // Replacing the entire baseline also forgets removed or unreadable devices.
        defer { previous = current }
        guard !current.isEmpty else { return (.unavailable, [:], nil) }
        guard let elapsed, elapsed > 0 else { return (.collecting, [:], nil) }
        var rates: [Key: Rates] = [:]
        var input = 0.0
        var output = 0.0
        for (key, counters) in current {
            guard let old = previous[key], let delta = counters.delta(since: old) else { continue }
            let rate = Rates(input: Double(delta.input) / elapsed, output: Double(delta.output) / elapsed)
            rates[key] = rate
            input += rate.input
            output += rate.output
        }
        guard !rates.isEmpty else { return (.collecting, [:], nil) }
        return (.ready, rates, Rates(input: input, output: output))
    }
}
