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
        #if RECORDING
        if mode == "recording" {
            recordingProbe(store)
            return
        }
        #endif
        #if PAIRED
        // Isolate ordinary sampling from incident-triggered scans. Never silently
        // accept a run during which the system did trigger an incident.
        store.configureAlerts(AlertRules(cpuPercent: 100, recordSeconds: 3600, notifySeconds: 3600,
                                         pressure: .critical), notifications: false)
        #endif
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
            #if PAIRED
            precondition(store.incidents.events.isEmpty, "异常触发，请在无异常负载下重新测量")
            #endif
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

#if RECORDING
extension Benchmark {
    // Real clock, real process table. Output aggregate counts only.
    @MainActor static func recordingProbe(_ store: MetricsStore) {
        var samples = 0, rss = 0.0, notices = 0
        let token = store.$snapshot.dropFirst().sink { _ in
            samples += 1
            rss += Double(usage().ri_resident_size) / 1048576
        }
        defer { token.cancel() }
        store.onNotice = { _ in notices += 1 }
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        let started = Date(), before = usage()
        print("phase,seconds,samples,cpu_s,mean_rss_mib,end_rss_mib,interrupt_wakeups,process_scans,volume_queries,frames,incidents,notices")
        func checkpoint(_ phase: String) {
            let after = usage(), counts = BenchCounters.values
            let ticks = (after.ri_user_time - before.ri_user_time) + (after.ri_system_time - before.ri_system_time)
            let cpu = Double(ticks) * Double(scale.numer) / Double(scale.denom) / 1e9
            print(String(format: "%@,%.3f,%d,%.5f,%.2f,%.2f,%llu,%d,%d,%d,%d,%d", phase,
                         Date().timeIntervalSince(started), samples, cpu, rss / Double(max(1, samples)),
                         Double(after.ri_resident_size) / 1048576, after.ri_interrupt_wkups - before.ri_interrupt_wkups,
                         counts.0, counts.1, store.processHistory.count, store.incidents.events.count, notices))
            fflush(stdout)
        }

        store.start(interval: 1)
        store.startRecording(.hour)
        let id = store.recording?.id
        var first: Date?
        for minute in 1...60 {
            RunLoop.main.run(until: started.addingTimeInterval(Double(minute * 60)))
            checkpoint("minute\(minute)")
            if minute == 1 { first = store.processHistory.oldest }
            if minute == 10 || minute == 40 {
                precondition(first != nil && first.flatMap(store.processHistory.frame(at:))?.session == id)
                guard let app = store.processHistory.latest?.rankings.memory.first,
                      let child = app.children.first else { preconditionFailure("未采到进程内存") }
                precondition(child.value >= 1 && child.value <= app.value)
                precondition(store.processHistory.latest?.rankings.cpu.isEmpty == false)
            }
        }
        RunLoop.main.run(until: Date().addingTimeInterval(4))
        precondition(store.recording == nil && store.processHistory.count > 0)
        checkpoint("expired")
        let stopped = BenchCounters.values
        RunLoop.main.run(until: Date().addingTimeInterval(30))
        checkpoint("idle")
        precondition(stopped == BenchCounters.values && first.flatMap(store.processHistory.frame(at:)) == nil)
        store.startRecording(.fifteen)
        RunLoop.main.run(until: Date().addingTimeInterval(10))
        precondition(store.processHistory.latest?.session == store.recording?.id && store.recording?.id != id)
        store.stopRecording()
        checkpoint("stopped")
        let final = BenchCounters.values
        RunLoop.main.run(until: Date().addingTimeInterval(20))
        checkpoint("idleAgain")
        precondition(final == BenchCounters.values && final.1 == 0 && notices == 0)
        token.cancel()
        store.shutdown()
        precondition(store.processHistory.count == 0 && store.history.lastDate == nil && store.recording == nil)
        checkpoint("shutdown")
    }
}
#endif
