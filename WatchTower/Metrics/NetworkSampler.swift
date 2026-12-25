import Darwin
import Foundation

final class NetworkSampler {
    private var previousIn: UInt64?
    private var previousOut: UInt64?
    private var previousInterfaces: [String: (inBytes: UInt64, outBytes: UInt64)] = [:]
    private var previousSampleAt: Date?

    func sample() -> NetworkSnapshot {
        var snapshot = NetworkSnapshot()
        let current = interfaceCounters()
        let now = Date()
        let totalIn = current.values.reduce(UInt64(0)) { $0 + $1.inBytes }
        let totalOut = current.values.reduce(UInt64(0)) { $0 + $1.outBytes }
        snapshot.downloadTotal = totalIn
        snapshot.uploadTotal = totalOut

        if let previousIn, let previousOut, let previousSampleAt {
            let dt = now.timeIntervalSince(previousSampleAt)
            if dt > 0 {
                snapshot.downloadBytesPerSecond = Double(delta(totalIn, previousIn)) / dt
                snapshot.uploadBytesPerSecond = Double(delta(totalOut, previousOut)) / dt
            }
        } else {
            snapshot.downloadBytesPerSecond = 0
            snapshot.uploadBytesPerSecond = 0
        }

        var interfaces: [NetworkInterfaceMetric] = []
        for (name, counters) in current {
            let previous = previousInterfaces[name]
            let dt = previousSampleAt.map { now.timeIntervalSince($0) } ?? 0
            let down = (previous != nil && dt > 0) ? Double(delta(counters.inBytes, previous!.inBytes)) / dt : 0
            let up = (previous != nil && dt > 0) ? Double(delta(counters.outBytes, previous!.outBytes)) / dt : 0
            if counters.inBytes > 0 || counters.outBytes > 0 {
                interfaces.append(
                    NetworkInterfaceMetric(
                        name: name,
                        downloadBytesPerSecond: down,
                        uploadBytesPerSecond: up,
                        downloadTotal: counters.inBytes,
                        uploadTotal: counters.outBytes
                    )
                )
            }
        }
        snapshot.interfaces = interfaces.sorted {
            ($0.downloadBytesPerSecond + $0.uploadBytesPerSecond) > ($1.downloadBytesPerSecond + $1.uploadBytesPerSecond)
        }

        previousIn = totalIn
        previousOut = totalOut
        previousInterfaces = current
        previousSampleAt = now
        return snapshot
    }

    private func interfaceCounters() -> [String: (inBytes: UInt64, outBytes: UInt64)] {
        var result: [String: (inBytes: UInt64, outBytes: UInt64)] = [:]
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0 else { return result }
        defer { freeifaddrs(ifaddr) }

        var pointer = ifaddr
        while let current = pointer {
            let interface = current.pointee
            defer { pointer = interface.ifa_next }
            guard let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK) else { continue }
            let name = String(cString: interface.ifa_name)
            if shouldSkip(name) { continue }
            guard let data = interface.ifa_data else { continue }
            let stats = data.assumingMemoryBound(to: if_data.self).pointee
            result[name] = (UInt64(stats.ifi_ibytes), UInt64(stats.ifi_obytes))
        }
        return result
    }

    private func shouldSkip(_ name: String) -> Bool {
        name == "lo0" || name.hasPrefix("awdl") || name.hasPrefix("llw") || name.hasPrefix("utun") || name.hasPrefix("anpi") || name.hasPrefix("ap")
    }

    private func delta(_ current: UInt64, _ previous: UInt64) -> UInt64 {
        current >= previous ? current - previous : current
    }
}
