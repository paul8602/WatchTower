import Darwin
import Foundation

enum MemoryPressure: Int32 {
    case normal = 1, warning = 2, critical = 4

    var title: String {
        switch self {
        case .normal: return "正常"
        case .warning: return "警告"
        case .critical: return "严重"
        }
    }
}

final class MemorySampler {
    private var previousPages: Counters?

    func sample(elapsed: TimeInterval?) -> MemorySnapshot {
        var snapshot = sample(stats: vmStatistics(), total: ProcessInfo.processInfo.physicalMemory,
                              pageSize: UInt64(vm_kernel_page_size), elapsed: elapsed)
        snapshot.pressure = memoryPressure()
        let swap = swapUsage()
        snapshot.swapUsedBytes = swap?.used
        snapshot.swapTotalBytes = swap?.total
        return snapshot
    }

    func sample(stats: vm_statistics64?, total: UInt64, pageSize: UInt64, elapsed: TimeInterval?) -> MemorySnapshot {
        var snapshot = MemorySnapshot()
        snapshot.totalBytes = total
        guard let stats else {
            previousPages = nil
            return snapshot
        }

        let internalPages = UInt64(stats.internal_page_count)
        let purgeable = UInt64(stats.purgeable_count)
        let app = (internalPages - min(internalPages, purgeable)) * pageSize
        let wired = UInt64(stats.wire_count) * pageSize
        let compressed = UInt64(stats.compressor_page_count) * pageSize
        // The free_count exported by host_statistics64 already includes speculative pages.
        let available = UInt64(stats.free_count) + purgeable + UInt64(stats.external_page_count)
        snapshot.appBytes = app
        snapshot.wiredBytes = wired
        snapshot.compressedBytes = compressed
        snapshot.availableBytes = min(available * pageSize, total)
        if total > 0 {
            snapshot.usedPercent = min(100, Double(app + wired + compressed) / Double(total) * 100)
        }

        let counts = Counters(input: UInt64(stats.pageins), output: UInt64(stats.pageouts))
        snapshot.pagingState = .collecting
        if let elapsed, elapsed > 0, let previousPages, let delta = counts.delta(since: previousPages) {
            snapshot.pageInBytesPerSecond = Double(delta.input) * Double(pageSize) / elapsed
            snapshot.pageOutBytesPerSecond = Double(delta.output) * Double(pageSize) / elapsed
            snapshot.pagingState = .ready
        }
        previousPages = counts
        return snapshot
    }

    private func vmStatistics() -> vm_statistics64? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, rebound, &count)
            }
        }
        return result == KERN_SUCCESS ? stats : nil
    }

    private func memoryPressure() -> MemoryPressure? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0,
              size == MemoryLayout<Int32>.size else { return nil }
        return MemoryPressure(rawValue: level)
    }

    private func swapUsage() -> (used: UInt64, total: UInt64)? {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 else { return nil }
        return (swap.xsu_used, swap.xsu_total)
    }
}
