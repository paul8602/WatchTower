import AppKit
import Darwin
import Foundation

final class ProcessSampler {
    struct Reading {
        let started: UInt64
        let cpuTicks: UInt64
        let memoryBytes: UInt64
        let id: String
        let name: String
        var path: String?
        var processName: String?
    }

    typealias Ranking = (memory: [ProcessMetric], cpu: [ProcessMetric], cpuState: SampleState,
                         all: [ProcessListEntry]?, recorded: RecordedRankings?, comparisons: ProcessComparisons?)
    private var previous: [pid_t: (started: UInt64, cpuTicks: UInt64)] = [:]
    typealias Identity = (id: String, name: String, path: String?)
    static let identityLimit = 1024
    private var identities: [pid_t: (started: UInt64, identity: Identity)] = [:]
    private var iconCache: [String: NSImage] = [:]
    private let listPIDs: () -> [pid_t]
    private let resolve: (pid_t) -> Identity
    private let loadIcon: (String) -> NSImage

    init(listPIDs: @escaping () -> [pid_t] = { ProcessSampler.allPIDs() },
         resolve: @escaping (pid_t) -> Identity = ProcessSampler.resolveIdentity,
         loadIcon: @escaping (String) -> NSImage = { path in
             let image = NSWorkspace.shared.icon(forFile: path)
             image.size = NSSize(width: 32, height: 32)
             return image
         }) {
        self.listPIDs = listPIDs
        self.resolve = resolve
        self.loadIcon = loadIcon
    }

    func reset() {
        if !previous.isEmpty { previous.removeAll() }
        if !identities.isEmpty { identities.removeAll() }
        if !iconCache.isEmpty { iconCache.removeAll() }
    }

    var cachedIdentities: Int { identities.count }
    var cachedIcons: Int { iconCache.count }

    // proc_taskinfo reports Mach ticks, which are not nanoseconds on Apple silicon.
    static let secondsPerTick: Double = {
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        return Double(scale.numer) / Double(scale.denom) / 1e9
    }()

    func sample(demand: SamplingDemand, elapsed: TimeInterval?) -> Ranking {
        sample(pids: listPIDs(), demand: demand, elapsed: elapsed, fallbackName: Self.shortName) {
            readProcess($0, includeName: demand.allProcesses || demand.recording)
        }
    }

    func sample(pids: [pid_t], demand: SamplingDemand, elapsed: TimeInterval?,
                fallbackName: (pid_t) -> String? = { _ in nil },
                read: (pid_t) -> Reading?) -> Ranking {
        var groups: [String: AggregatedProcess] = [:]
        var current: [pid_t: (started: UInt64, cpuTicks: UInt64)] = [:]
        var all: [ProcessListEntry]? = demand.allProcesses ? [] : nil
        all?.reserveCapacity(pids.count)
        var unavailable = Set<pid_t>()
        var members: [String: [ProcessListEntry]] = [:]
        var targets: [pid_t: ProcessListEntry] = [:]
        let needsRanking = demand.capture || demand.recording || demand.memoryRows > 0 || demand.cpuRows > 0

        for pid in pids where pid >= 0 && current[pid] == nil {
            guard pid > 0 || demand.allProcesses else { continue }
            let comparing = demand.comparisonPIDs.contains(pid)
            if unavailable.contains(pid) { continue }
            guard let row = read(pid) else {
                // The OS can enumerate a PID without allowing its resource counters to be read.
                guard demand.allProcesses || comparing else { continue }
                unavailable.insert(pid)
                let entry = ProcessListEntry(pid: pid, started: nil,
                    name: fallbackName(pid) ?? (pid == 0 ? "kernel_task" : "未知进程"),
                    application: nil, memoryBytes: nil, cpuPercent: nil)
                all?.append(entry)
                if comparing { targets[pid] = entry }
                continue
            }
            current[pid] = (row.started, row.cpuTicks)
            var cpu: Double?
            if let elapsed, elapsed > 0, let old = previous[pid],
               row.started == old.started, row.cpuTicks >= old.cpuTicks {
                let seconds = Double(row.cpuTicks - old.cpuTicks) * Self.secondsPerTick
                cpu = seconds / elapsed * 100
            }
            if demand.recording || demand.allProcesses || comparing {
                let entry = ProcessListEntry(pid: pid, started: row.started,
                    name: row.processName ?? row.name, application: row.name,
                    memoryBytes: row.memoryBytes, cpuPercent: cpu)
                all?.append(entry)
                if comparing { targets[pid] = entry }
                if demand.recording && pid > 0 { members[row.id, default: []].append(entry) }
            }
            guard needsRanking, pid > 0 else { continue }
            var group = groups[row.id] ?? AggregatedProcess(id: row.id, name: row.name, path: row.path)
            group.memoryBytes += row.memoryBytes
            if let cpu { group.cpuPercent = (group.cpuPercent ?? 0) + cpu }
            groups[row.id] = group
        }
        previous = current
        identities = identities.filter { current[$0.key]?.started == $0.value.started }

        // Numeric ranking precedes icon lookup. Retain only the union of visible rows.
        var visibleIcons: [String: NSImage] = [:]
        func metrics(_ ranked: [AggregatedProcess], rows: Int) -> [ProcessMetric] {
            let count = demand.capture ? max(10, rows) : rows
            return ranked.prefix(count).enumerated().map { index, group in
                var icon: NSImage?
                if index < rows, let path = group.path, !path.isEmpty {
                    // A cached image can still be displayed by the previous snapshot.
                    let image = visibleIcons[path] ?? iconCache[path] ?? loadIcon(path)
                    visibleIcons[path] = image
                    icon = image
                }
                return ProcessMetric(id: group.id, name: group.name, memoryBytes: group.memoryBytes,
                                     cpuPercent: group.cpuPercent, icon: icon)
            }
        }
        let byMemory = demand.memoryRows > 0 || demand.capture || demand.recording
            ? groups.values.sorted {
                $0.memoryBytes == $1.memoryBytes ? $0.id < $1.id : $0.memoryBytes > $1.memoryBytes
            } : []
        let byCPU = demand.cpuRows > 0 || demand.capture || demand.recording
            ? groups.values.filter { $0.cpuPercent != nil }.sorted {
                $0.cpuPercent == $1.cpuPercent ? $0.id < $1.id : ($0.cpuPercent ?? 0) > ($1.cpuPercent ?? 0)
            } : []
        let memory = metrics(byMemory, rows: demand.memoryRows)
        let cpu = metrics(byCPU, rows: demand.cpuRows)
        iconCache = visibleIcons
        let state: SampleState = current.isEmpty ? .unavailable : (byCPU.isEmpty ? .collecting : .ready)
        let recorded = demand.recording ? RecordedRankings(
            cpu: Self.record(byCPU, members: members, cpu: true),
            memory: Self.record(byMemory, members: members, cpu: false)) : nil
        let comparisons = demand.comparisonPIDs.isEmpty ? nil : ProcessComparisons(
            requested: demand.comparisonPIDs, rows: targets, available: !pids.isEmpty)
        return (memory, cpu, state, all, recorded, comparisons)
    }

    private static func record(_ groups: [AggregatedProcess], members: [String: [ProcessListEntry]],
                               cpu: Bool) -> [RecordedRankings.Application] {
        groups.prefix(5).compactMap { group in
            guard let total = cpu ? group.cpuPercent : Double(group.memoryBytes) else { return nil }
            let sorted = (members[group.id] ?? []).compactMap { entry -> RecordedRankings.Process? in
                guard let value = cpu ? entry.cpuPercent : entry.memoryBytes.map({ Double($0) }) else { return nil }
                return RecordedRankings.Process(id: entry.id, name: RecordedRankings.displayName(entry.name), value: value)
            }.sorted { $0.value == $1.value ? $0.id.pid < $1.id.pid : $0.value > $1.value }
            return RecordedRankings.Application(name: RecordedRankings.displayName(group.name),
                                                value: total, children: Array(sorted.prefix(3)))
        }
    }

    static func allPIDs(list: (UnsafeMutableRawPointer?, Int32) -> Int32 = proc_listallpids) -> [pid_t] {
        let count = list(nil, 0)
        guard count > 0 else { return [] }
        var capacity = Int(count) + 32
        for attempt in 0..<3 {
            var pids = [pid_t](repeating: 0, count: capacity)
            // The argument is a byte length, but proc_listallpids returns an item count.
            let actual = pids.withUnsafeMutableBytes { list($0.baseAddress, Int32($0.count)) }
            guard actual > 0 else { return [] }
            if actual < capacity || attempt == 2 { return Array(pids.prefix(Int(actual))) }
            capacity *= 2
        }
        return []
    }

    func identity(for pid: pid_t, started: UInt64) -> Identity {
        if let cached = identities[pid], cached.started == started { return cached.identity }
        let value = resolve(pid)
        if identities[pid] != nil || identities.count < Self.identityLimit {
            identities[pid] = (started, value)
        }
        return value
    }

    private static func string<T>(_ field: T) -> String? {
        withUnsafeBytes(of: field) { bytes in
            let name = bytes.prefix { $0 != 0 }
            return name.isEmpty ? nil : String(decoding: name, as: UTF8.self)
        }
    }

    private static func shortName(_ pid: pid_t) -> String? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return nil }
        return string(info.pbsi_comm)
    }

    private func readProcess(_ pid: pid_t, includeName: Bool) -> Reading? {
        var info = proc_taskallinfo()
        let size = Int32(MemoryLayout<proc_taskallinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &info, size) == size else { return nil }
        let start = info.pbsd.pbi_start_tvsec * 1_000_000 + info.pbsd.pbi_start_tvusec
        let identity = identity(for: pid, started: start)
        let processName = includeName ? Self.string(info.pbsd.pbi_name) ?? Self.string(info.pbsd.pbi_comm) : nil
        return Reading(started: start, cpuTicks: info.ptinfo.pti_total_user + info.ptinfo.pti_total_system,
                       memoryBytes: info.ptinfo.pti_resident_size, id: identity.id,
                       name: identity.name, path: identity.path, processName: processName)
    }

    private static func resolveIdentity(_ pid: pid_t) -> (id: String, name: String, path: String?) {
        if let app = NSRunningApplication(processIdentifier: pid), let name = app.localizedName, !name.isEmpty {
            let path = app.bundleURL?.path
            // A nested .app (for example a browser renderer) can have its own
            // NSRunningApplication and bundle ID. Count it under the outer app.
            if let path, path.contains(".app/"), let outer = enclosingAppPath(path) {
                return appIdentity(at: outer)
            }
            let id = app.bundleIdentifier ?? path ?? "pid-\(pid)"
            return (id, name, path)
        }

        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let pathLength = proc_pidpath(pid, &pathBuffer, UInt32(MAXPATHLEN))
        if pathLength > 0 {
            let path = String(cString: pathBuffer)
            if let appPath = enclosingAppPath(path) {
                return appIdentity(at: appPath)
            }
            let name = URL(fileURLWithPath: path).lastPathComponent
            return (path, name, path)
        }

        var nameBuffer = [CChar](repeating: 0, count: 256)
        proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
        let name = String(cString: nameBuffer)
        return ("pid-\(pid)", name.isEmpty ? "pid \(pid)" : name, nil)
    }

    private static func appIdentity(at path: String) -> Identity {
        let bundle = Bundle(path: path)
        let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        return (bundle?.bundleIdentifier ?? path, name, path)
    }

    static func enclosingAppPath(_ path: String) -> String? {
        let components = path.split(separator: "/")
        var built: [String] = []
        for component in components {
            built.append(String(component))
            if component.hasSuffix(".app") {
                return "/" + built.joined(separator: "/")
            }
        }
        return nil
    }
}

private struct AggregatedProcess {
    let id: String
    let name: String
    let path: String?
    var memoryBytes: UInt64 = 0
    var cpuPercent: Double?
}
