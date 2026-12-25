import Darwin
import Foundation
import IOKit

final class CPUSampler {
    private var previousTicks: [(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)] = []

    func sample() -> CPUSnapshot {
        var snapshot = CPUSnapshot()
        snapshot.thermalState = ProcessInfo.processInfo.thermalState
        snapshot.loadAverage = loadAverages()
        snapshot.temperatureCelsius = TemperatureSampler.cpuTemperature()

        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let result = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
        guard result == KERN_SUCCESS, let info else { return snapshot }
        defer {
            let size = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        var current: [(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)] = []
        current.reserveCapacity(Int(cpuCount))
        for index in 0..<Int(cpuCount) {
            let offset = Int(CPU_STATE_MAX) * index
            current.append((
                user: UInt32(bitPattern: info[offset + Int(CPU_STATE_USER)]),
                system: UInt32(bitPattern: info[offset + Int(CPU_STATE_SYSTEM)]),
                idle: UInt32(bitPattern: info[offset + Int(CPU_STATE_IDLE)]),
                nice: UInt32(bitPattern: info[offset + Int(CPU_STATE_NICE)])
            ))
        }

        if previousTicks.count == current.count {
            var cores: [Double] = []
            var totalBusy: Double = 0
            var totalAll: Double = 0
            for (old, new) in zip(previousTicks, current) {
                let user = Double(new.user &- old.user)
                let system = Double(new.system &- old.system)
                let idle = Double(new.idle &- old.idle)
                let nice = Double(new.nice &- old.nice)
                let busy = user + system + nice
                let all = busy + idle
                cores.append(all > 0 ? min(100, busy / all * 100) : 0)
                totalBusy += busy
                totalAll += all
            }
            snapshot.corePercents = cores
            snapshot.totalPercent = totalAll > 0 ? min(100, totalBusy / totalAll * 100) : 0
        } else {
            snapshot.corePercents = Array(repeating: 0, count: current.count)
            snapshot.totalPercent = 0
        }

        previousTicks = current
        return snapshot
    }

    private func loadAverages() -> (Double, Double, Double)? {
        var loads = [Double](repeating: 0, count: 3)
        guard getloadavg(&loads, 3) == 3 else { return nil }
        return (loads[0], loads[1], loads[2])
    }
}

enum TemperatureSampler {
    static func cpuTemperature() -> Double? {
        if let value = hidTemperature() {
            return value
        }
        return nil
    }

    private static func hidTemperature() -> Double? {
        // Best-effort public IOKit lookup. Apple Silicon sensors usually require HID events,
        // so this returns nil when no readable property is exposed.
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleEmbeddedNVMeTemperatureSensor"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            if let number = IORegistryEntryCreateCFProperty(service, "CurrentTemperature" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber {
                let raw = number.doubleValue
                if raw > 200 {
                    return raw / 100
                }
                if raw > 0 {
                    return raw
                }
            }
        }
        return nil
    }
}

extension ProcessInfo.ThermalState {
    var title: String {
        switch self {
        case .nominal: return "正常"
        case .fair: return "偏热"
        case .serious: return "较热"
        case .critical: return "过热"
        @unknown default: return "未知"
        }
    }
}
