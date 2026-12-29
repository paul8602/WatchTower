import Foundation

/// Only visible rows need icons. A capture can request both lists without any icons.
struct SamplingDemand: Equatable {
    var cpuRows = 0
    var memoryRows = 0
    var volumes = false
    var capture = false
    var allProcesses = false

    var processes: Bool { cpuRows > 0 || memoryRows > 0 || capture || allProcesses }

    mutating func include(tab: MetricTab, compact: Bool) {
        let rows = compact ? 5 : 10
        switch tab {
        case .cpu: cpuRows = max(cpuRows, rows)
        case .memory: memoryRows = max(memoryRows, rows)
        case .disk: volumes = true
        case .gpu, .network: break
        }
    }
}

enum SamplingConsumer: Equatable {
    case page(MetricTab, compact: Bool)
    case processList
}

struct SamplingSchedule {
    private var consumers: [UUID: SamplingConsumer] = [:]
    private(set) var demand = SamplingDemand()
    var interval: TimeInterval = 1
    var isBackground: Bool { consumers.isEmpty }
    var cadence: TimeInterval { isBackground ? max(interval * 2, 2) : interval }

    @discardableResult
    mutating func update(id: UUID, tab: MetricTab?, compact: Bool) -> Bool {
        update(id: id, consumer: tab.map { .page($0, compact: compact) })
    }

    @discardableResult
    mutating func update(id: UUID, consumer next: SamplingConsumer?) -> Bool {
        guard consumers[id] != next else { return false }
        consumers[id] = next
        demand = consumers.values.reduce(into: SamplingDemand()) {
            switch $1 {
            case let .page(tab, compact): $0.include(tab: tab, compact: compact)
            case .processList: $0.allProcesses = true
            }
        }
        return true
    }
}
