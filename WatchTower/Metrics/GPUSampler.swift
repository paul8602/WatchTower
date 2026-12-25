import Foundation
import IOKit

final class GPUSampler {
    func sample() -> GPUSnapshot {
        var snapshot = GPUSnapshot()
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else {
            return snapshot
        }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }

            if snapshot.name == nil,
               let model = IORegistryEntryCreateCFProperty(service, "model" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() {
                snapshot.name = model as? String
            }

            guard let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] else {
                continue
            }

            snapshot.utilizationPercent = double(stats["Device Utilization %"]) ?? snapshot.utilizationPercent
            snapshot.rendererPercent = double(stats["Renderer Utilization %"]) ?? snapshot.rendererPercent
            snapshot.tilerPercent = double(stats["Tiler Utilization %"]) ?? snapshot.tilerPercent
            snapshot.usedMemoryBytes = uint64(stats["In use system memory"]) ?? snapshot.usedMemoryBytes
            snapshot.allocatedMemoryBytes = uint64(stats["Alloc system memory"]) ?? snapshot.allocatedMemoryBytes
        }
        return snapshot
    }

    private func double(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        return nil
    }

    private func uint64(_ value: Any?) -> UInt64? {
        if let number = value as? NSNumber { return number.uint64Value }
        if let value = value as? UInt64 { return value }
        if let value = value as? Int { return UInt64(max(0, value)) }
        return nil
    }
}
