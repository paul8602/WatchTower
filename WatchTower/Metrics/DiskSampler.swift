import Foundation
import IOKit

final class DiskSampler {
    private var previousRead: UInt64?
    private var previousWrite: UInt64?
    private var previousSampleAt: Date?

    func sample() -> DiskSnapshot {
        var snapshot = DiskSnapshot()
        snapshot.volumes = volumes()

        let totals = ioTotals()
        let now = Date()
        if let previousRead, let previousWrite, let previousSampleAt {
            let dt = now.timeIntervalSince(previousSampleAt)
            if dt > 0 {
                snapshot.readBytesPerSecond = Double(totals.read &- previousRead) / dt
                snapshot.writeBytesPerSecond = Double(totals.write &- previousWrite) / dt
            }
        } else {
            snapshot.readBytesPerSecond = 0
            snapshot.writeBytesPerSecond = 0
        }
        previousRead = totals.read
        previousWrite = totals.write
        previousSampleAt = now
        return snapshot
    }

    private func volumes() -> [DiskVolumeMetric] {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeIsBrowsableKey,
            .volumeIsLocalKey
        ]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        var result: [DiskVolumeMetric] = []
        var seen = Set<String>()

        for url in urls {
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.volumeIsLocal == false { continue }
            let total = UInt64(values.volumeTotalCapacity ?? 0)
            let free = UInt64(values.volumeAvailableCapacity ?? 0)
            guard total > 0 else { continue }
            let path = url.path
            if path.hasPrefix("/System/Volumes/") && path != "/System/Volumes/Data" { continue }
            let name = values.volumeName ?? url.lastPathComponent
            let key = "\(name)-\(total)"
            if seen.contains(key) { continue }
            seen.insert(key)
            result.append(DiskVolumeMetric(name: name, path: path, totalBytes: total, freeBytes: free))
        }

        if result.isEmpty, let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: Set(keys)) {
            result.append(
                DiskVolumeMetric(
                    name: values.volumeName ?? "Macintosh HD",
                    path: "/",
                    totalBytes: UInt64(values.volumeTotalCapacity ?? 0),
                    freeBytes: UInt64(values.volumeAvailableCapacity ?? 0)
                )
            )
        }
        return result.sorted { $0.totalBytes > $1.totalBytes }
    }

    private func ioTotals() -> (read: UInt64, write: UInt64) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS else {
            return (0, 0)
        }
        defer { IOObjectRelease(iterator) }

        var read: UInt64 = 0
        var write: UInt64 = 0
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            guard let stats = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] else {
                continue
            }
            read += uint64(stats["Bytes (Read)"])
            write += uint64(stats["Bytes (Write)"])
        }
        return (read, write)
    }

    private func uint64(_ value: Any?) -> UInt64 {
        if let number = value as? NSNumber { return number.uint64Value }
        if let value = value as? UInt64 { return value }
        if let value = value as? Int { return UInt64(max(0, value)) }
        return 0
    }
}
