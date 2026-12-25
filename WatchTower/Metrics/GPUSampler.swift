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

            let model = IORegistryEntryCreateCFProperty(service, "model" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
            guard let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] else {
                if snapshot.name == nil { snapshot.name = model }
                continue
            }
            // Never combine a device name with statistics from a different accelerator.
            let candidate = Self.snapshot(name: model, stats: stats)
            if candidate.utilizationPercent != nil { return candidate }
            if snapshot.usedMemoryBytes == nil { snapshot = candidate }
        }
        return snapshot
    }

    static func snapshot(name: String?, stats: [String: Any]) -> GPUSnapshot {
        func percent(_ key: String) -> Double? {
            guard let value = (stats[key] as? NSNumber)?.doubleValue, (0...100).contains(value) else { return nil }
            return value
        }
        func bytes(_ key: String) -> UInt64? {
            guard let value = stats[key] as? NSNumber, value.int64Value >= 0 else { return nil }
            return value.uint64Value
        }
        return GPUSnapshot(name: name, utilizationPercent: percent("Device Utilization %"),
                           rendererPercent: percent("Renderer Utilization %"), tilerPercent: percent("Tiler Utilization %"),
                           usedMemoryBytes: bytes("In use system memory"), allocatedMemoryBytes: bytes("Alloc system memory"))
    }
}
