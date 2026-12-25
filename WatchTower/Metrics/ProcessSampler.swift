import AppKit
import Darwin
import Foundation

final class ProcessSampler {
    private var previousCPUTime: [pid_t: UInt64] = [:]
    private var previousSampleAt: Date?
    private var iconCache: [String: NSImage] = [:]

    func sample(limit: Int) -> (memory: [ProcessMetric], cpu: [ProcessMetric]) {
        let now = Date()
        let dt = previousSampleAt.map { now.timeIntervalSince($0) } ?? 0
        let pids = allPIDs()
        var groups: [String: AggregatedProcess] = [:]
        var currentCPUTime: [pid_t: UInt64] = [:]

        for pid in pids where pid > 0 {
            guard let usage = processUsage(pid) else { continue }
            currentCPUTime[pid] = usage.cpuTime
            let identity = resolveIdentity(pid)
            var group = groups[identity.id] ?? AggregatedProcess(id: identity.id, name: identity.name, path: identity.path)
            group.memoryBytes += usage.memoryBytes
            if dt > 0, let previous = previousCPUTime[pid], usage.cpuTime >= previous {
                let delta = Double(usage.cpuTime - previous) / 1_000_000_000
                group.cpuPercent += delta / dt * 100
            }
            groups[identity.id] = group
        }

        previousCPUTime = currentCPUTime
        previousSampleAt = now

        let processes = groups.values.map { group in
            ProcessMetric(
                id: group.id,
                name: group.name,
                memoryBytes: group.memoryBytes,
                cpuPercent: group.cpuPercent,
                icon: icon(for: group.path)
            )
        }

        let memoryTop = processes.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(limit)
        let cpuTop = processes.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(limit)
        return (Array(memoryTop), Array(cpuTop))
    }

    private func allPIDs() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let bytes = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard bytes > 0 else { return [] }
        let actual = Int(bytes) / MemoryLayout<pid_t>.stride
        return Array(pids.prefix(actual))
    }

    private func processUsage(_ pid: pid_t) -> (memoryBytes: UInt64, cpuTime: UInt64)? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.stride)
        let result = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size)
        guard result == size else { return nil }
        return (UInt64(info.pti_resident_size), info.pti_total_user + info.pti_total_system)
    }

    private func resolveIdentity(_ pid: pid_t) -> (id: String, name: String, path: String?) {
        if let app = NSRunningApplication(processIdentifier: pid), let name = app.localizedName, !name.isEmpty {
            let path = app.bundleURL?.path
            let id = app.bundleIdentifier ?? path ?? "pid-\(pid)"
            return (id, name, path)
        }

        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let pathLength = proc_pidpath(pid, &pathBuffer, UInt32(MAXPATHLEN))
        if pathLength > 0 {
            let path = String(cString: pathBuffer)
            if let appPath = enclosingAppPath(path) {
                let bundle = Bundle(path: appPath)
                let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? URL(fileURLWithPath: appPath).deletingPathExtension().lastPathComponent
                let id = bundle?.bundleIdentifier ?? appPath
                return (id, name, appPath)
            }
            let name = URL(fileURLWithPath: path).lastPathComponent
            return (path, name, path)
        }

        var nameBuffer = [CChar](repeating: 0, count: 256)
        proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
        let name = String(cString: nameBuffer)
        return ("pid-\(pid)", name.isEmpty ? "pid \(pid)" : name, nil)
    }

    private func enclosingAppPath(_ path: String) -> String? {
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

    private func icon(for path: String?) -> NSImage? {
        guard let path, !path.isEmpty else { return nil }
        if let cached = iconCache[path] {
            return cached
        }
        let image = NSWorkspace.shared.icon(forFile: path)
        image.size = NSSize(width: 32, height: 32)
        iconCache[path] = image
        return image
    }
}

private struct AggregatedProcess {
    let id: String
    let name: String
    let path: String?
    var memoryBytes: UInt64 = 0
    var cpuPercent: Double = 0
}
