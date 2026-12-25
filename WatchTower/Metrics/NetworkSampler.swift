import Darwin
import Foundation

final class NetworkSampler {
    struct Interface: Hashable {
        let name: String
        let index: UInt32
    }

    private var tracker = RateTracker<Interface>()

    func sample(elapsed: TimeInterval?) -> NetworkSnapshot {
        sample(interfaceCounters(), elapsed: elapsed)
    }

    func sample(_ current: [Interface: Counters], elapsed: TimeInterval?) -> NetworkSnapshot {
        let result = tracker.update(current, elapsed: elapsed)
        var snapshot = NetworkSnapshot()
        snapshot.state = result.state
        guard !current.isEmpty else { return snapshot }

        snapshot.downloadTotal = current.values.reduce(0) { $0 + $1.input }
        snapshot.uploadTotal = current.values.reduce(0) { $0 + $1.output }
        snapshot.downloadBytesPerSecond = result.total?.input
        snapshot.uploadBytesPerSecond = result.total?.output
        for (key, counts) in current where counts.input > 0 || counts.output > 0 {
            let rate = result.rates[key]
            snapshot.interfaces.append(NetworkInterfaceMetric(
                name: key.name,
                downloadBytesPerSecond: rate?.input,
                uploadBytesPerSecond: rate?.output,
                downloadTotal: counts.input,
                uploadTotal: counts.output
            ))
        }
        snapshot.interfaces.sort { $0.throughput > $1.throughput }
        return snapshot
    }

    private func interfaceCounters() -> [Interface: Counters] {
        var result: [Interface: Counters] = [:]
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
            let index = UInt32(UnsafeRawPointer(addr).assumingMemoryBound(to: sockaddr_dl.self).pointee.sdl_index)
            result[Interface(name: name, index: index)] = Counters(input: UInt64(stats.ifi_ibytes), output: UInt64(stats.ifi_obytes))
        }
        return result
    }

    private func shouldSkip(_ name: String) -> Bool {
        name == "lo0" || name.hasPrefix("awdl") || name.hasPrefix("llw") || name.hasPrefix("utun") || name.hasPrefix("anpi") || name.hasPrefix("ap")
    }
}

private extension NetworkInterfaceMetric {
    var throughput: Double { (downloadBytesPerSecond ?? 0) + (uploadBytesPerSecond ?? 0) }
}
