import Foundation

/// Only visible rows need icons. A capture can request both lists without any icons.
struct SamplingDemand: Equatable {
    var cpuRows = 0
    var memoryRows = 0
    var volumes = false
    var capture = false

    var processes: Bool { cpuRows > 0 || memoryRows > 0 || capture }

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

struct SamplingSchedule {
    private struct Consumer: Equatable {
        let tab: MetricTab
        let compact: Bool
    }

    private var consumers: [UUID: Consumer] = [:]
    private(set) var demand = SamplingDemand()
    var interval: TimeInterval = 1
    var isBackground: Bool { consumers.isEmpty }
    var cadence: TimeInterval { isBackground ? max(interval * 2, 2) : interval }

    @discardableResult
    mutating func update(id: UUID, tab: MetricTab?, compact: Bool) -> Bool {
        let next = tab.map { Consumer(tab: $0, compact: compact) }
        guard consumers[id] != next else { return false }
        consumers[id] = next
        demand = consumers.values.reduce(into: SamplingDemand()) {
            $0.include(tab: $1.tab, compact: $1.compact)
        }
        return true
    }
}
