import Foundation
import IOKit

final class DiskSampler {
    private var tracker = RateTracker<UInt64>()

    private let readVolumes: () -> [DiskVolumeMetric]
    private var cachedVolumes: (uptime: TimeInterval, values: [DiskVolumeMetric])?

    init(readVolumes: @escaping () -> [DiskVolumeMetric] = DiskSampler.volumes) {
        self.readVolumes = readVolumes
    }

    func sample(elapsed: TimeInterval?) -> DiskSnapshot {
        sample(deviceCounters(), elapsed: elapsed)
    }

    func invalidateVolumes() { cachedVolumes = nil }

    func volumes(at uptime: TimeInterval) -> [DiskVolumeMetric] {
        if let cache = cachedVolumes, uptime >= cache.uptime, uptime - cache.uptime < 15 {
            return cache.values
        }
        let values = readVolumes()
        cachedVolumes = (uptime, values)
        return values
    }

    func sample(_ counters: [UInt64: Counters], elapsed: TimeInterval?) -> DiskSnapshot {
        let result = tracker.update(counters, elapsed: elapsed)
        var snapshot = DiskSnapshot()
        snapshot.state = result.state
        snapshot.readBytesPerSecond = result.total?.input
        snapshot.writeBytesPerSecond = result.total?.output
        return snapshot
    }

    private static func volumes() -> [DiskVolumeMetric] {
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

    private func deviceCounters() -> [UInt64: Counters] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS else {
            return [:]
        }
        defer { IOObjectRelease(iterator) }

        var counters: [UInt64: Counters] = [:]
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            guard let stats = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] else {
                continue
            }
            var registryID: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(service, &registryID) == KERN_SUCCESS,
                  let read = stats["Bytes (Read)"] as? NSNumber, read.int64Value >= 0,
                  let write = stats["Bytes (Write)"] as? NSNumber, write.int64Value >= 0 else { continue }
            counters[registryID] = Counters(input: read.uint64Value, output: write.uint64Value)
        }
        return counters
    }
}
