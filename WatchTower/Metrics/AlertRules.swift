import Foundation

struct AlertRules: Codable, Equatable {
    enum Pressure: String, Codable, CaseIterable {
        case warning, critical
        var title: String { self == .warning ? "警告及以上" : "仅严重" }
        func includes(_ level: MemoryPressure) -> Bool {
            level == .critical || (self == .warning && level == .warning)
        }
    }

    var cpuPercent = 90
    var recordSeconds = 10
    var notifySeconds = 60
    var pressure: Pressure = .warning

    var validationError: String? {
        guard (1...100).contains(cpuPercent) else { return "CPU 阈值应为 1 至 100 的整数。" }
        guard (1...3600).contains(recordSeconds), (1...3600).contains(notifySeconds) else {
            return "记录和提醒时长应为 1 至 3600 秒的整数。"
        }
        guard notifySeconds >= recordSeconds else { return "提醒时间不能早于记录时间。" }
        return nil
    }

    func sameCPU(as other: AlertRules) -> Bool {
        cpuPercent == other.cpuPercent && recordSeconds == other.recordSeconds && notifySeconds == other.notifySeconds
    }
}

struct RuleDraft: Equatable {
    var cpu: String
    var record: String
    var notify: String
    var pressure: AlertRules.Pressure

    init(_ rules: AlertRules) {
        cpu = String(rules.cpuPercent)
        record = String(rules.recordSeconds)
        notify = String(rules.notifySeconds)
        pressure = rules.pressure
    }

    private var parsed: AlertRules? {
        guard let cpu = Int(cpu), let record = Int(record), let notify = Int(notify) else { return nil }
        return AlertRules(cpuPercent: cpu, recordSeconds: record, notifySeconds: notify, pressure: pressure)
    }

    var error: String? {
        guard let parsed else { return "请完整填写阈值和时长，只能输入整数。" }
        return parsed.validationError
    }

    var validated: AlertRules? { error == nil ? parsed : nil }
}
