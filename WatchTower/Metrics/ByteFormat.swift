import Foundation

enum ByteFormat {
    static func memory(_ bytes: UInt64?) -> String {
        guard let bytes else { return "--" }
        let gb = Double(bytes) / 1_073_741_824
        if gb >= 10 {
            return String(format: "%.1f GB", gb)
        }
        if gb >= 1 {
            return String(format: "%.1f GB", gb)
        }
        let mb = Double(bytes) / 1_048_576
        if mb >= 1 {
            return String(format: "%.0f MB", mb)
        }
        let kb = Double(bytes) / 1024
        return String(format: "%.0f KB", kb)
    }

    static func rate(_ bytesPerSecond: Double?, state: SampleState = .ready) -> String {
        guard let bytesPerSecond else { return state.placeholder }
        let value = max(0, bytesPerSecond)
        if value >= 1_073_741_824 {
            return String(format: "%.1f GB/s", value / 1_073_741_824)
        }
        if value >= 1_048_576 {
            return String(format: "%.1f MB/s", value / 1_048_576)
        }
        if value >= 1024 {
            return String(format: "%.0f KB/s", value / 1024)
        }
        return String(format: "%.0f B/s", value)
    }

    static func percent(_ value: Double?) -> String {
        guard let value else { return "--" }
        return "\(Int(value.rounded()))%"
    }

    static func gigabytes(_ bytes: UInt64) -> String {
        String(format: "%.1f GB", Double(bytes) / 1_073_741_824)
    }
}

extension MetricTab {
    var isThroughput: Bool { self == .network || self == .disk }

    func formatTrend(_ value: Double) -> String {
        isThroughput ? ByteFormat.rate(value) : ByteFormat.percent(value)
    }
}
