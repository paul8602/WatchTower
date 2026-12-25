import Darwin
import Foundation

final class MemorySampler {
    private var previousPageIns: UInt64?
    private var previousPageOuts: UInt64?
    private var previousSampleAt: Date?

    func sample() -> MemorySnapshot {
        var snapshot = MemorySnapshot()
        let pageSize = UInt64(vm_kernel_page_size)
        let total = physicalMemory()
        snapshot.totalBytes = total

        if let stats = vmStatistics() {
            let appPages = UInt64(stats.internal_page_count) &- UInt64(stats.purgeable_count)
            let wiredPages = UInt64(stats.wire_count)
            let compressedPages = UInt64(stats.compressor_page_count)
            let availablePages = UInt64(stats.free_count)
                &+ UInt64(stats.speculative_count)
                &+ UInt64(stats.purgeable_count)
                &+ UInt64(stats.external_page_count)

            snapshot.appBytes = appPages * pageSize
            snapshot.wiredBytes = wiredPages * pageSize
            snapshot.compressedBytes = compressedPages * pageSize
            snapshot.availableBytes = min(availablePages * pageSize, total)

            let used = (snapshot.appBytes ?? 0) + (snapshot.wiredBytes ?? 0) + (snapshot.compressedBytes ?? 0)
            if total > 0 {
                snapshot.usedPercent = min(100, Double(used) / Double(total) * 100)
            }

            let now = Date()
            let pageIns = UInt64(stats.pageins)
            let pageOuts = UInt64(stats.pageouts)
            if let previousPageIns, let previousPageOuts, let previousSampleAt {
                let dt = now.timeIntervalSince(previousSampleAt)
                if dt > 0 {
                    snapshot.pageInBytesPerSecond = Double(pageIns &- previousPageIns) * Double(pageSize) / dt
                    snapshot.pageOutBytesPerSecond = Double(pageOuts &- previousPageOuts) * Double(pageSize) / dt
                }
            } else {
                snapshot.pageInBytesPerSecond = 0
                snapshot.pageOutBytesPerSecond = 0
            }
            previousPageIns = pageIns
            previousPageOuts = pageOuts
            previousSampleAt = now
        }

        snapshot.pressurePercent = memoryPressurePercent()
        let swap = swapUsage()
        snapshot.swapUsedBytes = swap.used
        snapshot.swapTotalBytes = swap.total
        return snapshot
    }

    private func physicalMemory() -> UInt64 {
        var value: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &value, &size, nil, 0)
        return value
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

    private func memoryPressurePercent() -> Double? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_level", &level, &size, nil, 0) == 0, (0...100).contains(level) {
            return Double(100 - level)
        }

        var pressure: Int32 = 0
        size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &size, nil, 0) == 0 {
            switch pressure {
            case 4: return 95
            case 2: return 70
            default: return 25
            }
        }
        return nil
    }

    private func swapUsage() -> (used: UInt64, total: UInt64) {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 else {
            return (0, 0)
        }
        return (swap.xsu_used, swap.xsu_total)
    }
}
