import Darwin
import Foundation

final class CPUSampler {
    typealias Ticks = (user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)
    private var previousTicks: [Ticks] = []

    func sample(elapsed: TimeInterval?) -> CPUSnapshot {
        var snapshot = sample(readTicks(), elapsed: elapsed)
        snapshot.thermalState = ProcessInfo.processInfo.thermalState
        snapshot.loadAverage = loadAverages()
        return snapshot
    }

    func sample(_ current: [Ticks], elapsed: TimeInterval?) -> CPUSnapshot {
        defer { previousTicks = current }
        var snapshot = CPUSnapshot()
        guard !current.isEmpty else { return snapshot }
        snapshot.state = .collecting
        guard elapsed != nil, previousTicks.count == current.count else { return snapshot }
        var cores: [Double?] = []
        var totalBusy = 0.0
        var totalAll = 0.0
        for (old, new) in zip(previousTicks, current) {
            guard new.user >= old.user, new.system >= old.system,
                  new.idle >= old.idle, new.nice >= old.nice else { return snapshot }
            let busy = Double(new.user - old.user) + Double(new.system - old.system) + Double(new.nice - old.nice)
            let all = busy + Double(new.idle - old.idle)
            totalBusy += busy
            totalAll += all
            cores.append(all == 0 ? nil : busy / all * 100)
        }
        guard totalAll > 0 else { return snapshot }
        snapshot.corePercents = cores
        snapshot.totalPercent = totalBusy / totalAll * 100
        snapshot.state = .ready
        return snapshot
    }

    private func readTicks() -> [Ticks] {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let result = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
        guard result == KERN_SUCCESS, let info else { return [] }
        defer {
            let size = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }
        guard Int(infoCount) >= Int(cpuCount) * Int(CPU_STATE_MAX) else { return [] }
        return (0..<Int(cpuCount)).map { index in
            let offset = Int(CPU_STATE_MAX) * index
            return (
                user: UInt32(bitPattern: info[offset + Int(CPU_STATE_USER)]),
                system: UInt32(bitPattern: info[offset + Int(CPU_STATE_SYSTEM)]),
                idle: UInt32(bitPattern: info[offset + Int(CPU_STATE_IDLE)]),
                nice: UInt32(bitPattern: info[offset + Int(CPU_STATE_NICE)])
            )
        }
    }

    private func loadAverages() -> (Double, Double, Double)? {
        var loads = [Double](repeating: 0, count: 3)
        guard getloadavg(&loads, 3) == 3 else { return nil }
        return (loads[0], loads[1], loads[2])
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
