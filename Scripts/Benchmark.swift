// A separate, offscreen workload. No windows, settings or app processes are modified.
import AppKit
import Combine
import SwiftUI

// benchmark.sh inserts calls at the two enumeration entry points in temporary
// copies of each revision. No counters or locks ship with the app.
enum BenchCounters {
    private static let lock = NSLock()
    private static var scans = 0
    private static var queries = 0

    static func scan() { lock.withLock { scans += 1 } }
    static func query() { lock.withLock { queries += 1 } }
    static var values: (Int, Int) { lock.withLock { (scans, queries) } }
}

@main
struct Benchmark {
    static func usage() -> rusage_info_v4 {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        precondition(result == 0)
        return info
    }

    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let mode = CommandLine.arguments[1]
        guard let seconds = Double(CommandLine.arguments[2]), seconds >= 4 else { exit(2) }
        let consumers = mode == "both" ? 2 : (mode == "panel" ? 1 : 0)
        let store = MetricsStore()
        let started = ProcessInfo.processInfo.systemUptime
        var first: [Double] = []
        var samples = 0
        var sumRSS = 0.0
        let token = store.$snapshot.dropFirst().sink { snapshot in
            samples += 1
            if first.count < 2 { first.append((ProcessInfo.processInfo.systemUptime - started) * 1000) }
            sumRSS += Double(usage().ri_resident_size) / 1048576
            if mode == "memory" { _ = ByteFormat.percent(snapshot.memory.usedPercent) }
            if mode == "cpu" { _ = ByteFormat.percent(snapshot.cpu.totalPercent) }
            for index in 0..<consumers {
                let page = MetricPageSwitcher(tab: .memory, snapshot: snapshot, compact: index == 0)
                let renderer = ImageRenderer(content: page.frame(width: index == 0 ? 332 : 700).themeAware())
                _ = renderer.cgImage
                if index == 1 {
                    #if INCIDENTS
                    let chart = HistoryChartView(tab: .memory, timeline: store.history.timeline(for: .memory),
                                                 incidents: store.incidents.events(for: .memory))
                    #elseif HOURLY_HISTORY
                    let chart = HistoryChartView(tab: .memory, timeline: store.history.timeline(for: .memory))
                    #else
                    let chart = HistoryChartView(title: "内存历史", points: store.memoryHistory, tint: .blue)
                    #endif
                    _ = ImageRenderer(content: chart.frame(width: 700).themeAware()).cgImage
                }
            }
        }
        let before = usage()
        for index in 0..<consumers {
            #if ON_DEMAND
            store.updateConsumer(id: UUID(), tab: .memory, compact: index == 0)
            #else
            store.setConsumerVisible(true)
            #endif
        }
        store.start(interval: 1)
        withExtendedLifetime(token) {
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
            let after = usage()
            let elapsed = ProcessInfo.processInfo.systemUptime - started
            var scale = mach_timebase_info_data_t()
            mach_timebase_info(&scale)
            let ticks = (after.ri_user_time - before.ri_user_time) + (after.ri_system_time - before.ri_system_time)
            let cpu = Double(ticks) * Double(scale.numer) / Double(scale.denom) / 1e9
            let rss = Double(after.ri_resident_size) / 1048576
            let wakes = after.ri_interrupt_wkups - before.ri_interrupt_wkups
            precondition(samples >= 2, "insufficient samples")
            let (scans, queries) = BenchCounters.values
            let meanRSS = sumRSS / Double(samples)
            let row = String(format: "%@,%.3f,%d,%.5f,%.2f,%llu,%.2f,%.2f,%.2f,%d,%d",
                             mode, elapsed, samples, cpu, rss, wakes, first[0], first[1], meanRSS, scans, queries)
            print(row)
        }
    }
}
