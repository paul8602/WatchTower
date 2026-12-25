import AppKit
import Foundation

enum MetricTab: String, CaseIterable, Identifiable {
    case cpu
    case network
    case gpu
    case disk
    case memory

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .network: return "网络"
        case .gpu: return "GPU"
        case .disk: return "磁盘"
        case .memory: return "内存"
        }
    }

    var symbol: String {
        switch self {
        case .cpu: return "waveform.path.ecg"
        case .network: return "chart.xyaxis.line"
        case .gpu: return "terminal"
        case .disk: return "internaldrive"
        case .memory: return "circle.hexagongrid.fill"
        }
    }
}

struct ProcessMetric: Identifiable, Hashable {
    let id: String
    let name: String
    let memoryBytes: UInt64
    let cpuPercent: Double
    let icon: NSImage?

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(memoryBytes)
        hasher.combine(cpuPercent)
    }

    static func == (lhs: ProcessMetric, rhs: ProcessMetric) -> Bool {
        lhs.id == rhs.id && lhs.memoryBytes == rhs.memoryBytes && lhs.cpuPercent == rhs.cpuPercent
    }
}

struct NetworkInterfaceMetric: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let downloadBytesPerSecond: Double
    let uploadBytesPerSecond: Double
    let downloadTotal: UInt64
    let uploadTotal: UInt64
}

struct DiskVolumeMetric: Identifiable, Hashable {
    var id: String { path }
    let name: String
    let path: String
    let totalBytes: UInt64
    let freeBytes: UInt64

    var usedBytes: UInt64 { totalBytes > freeBytes ? totalBytes - freeBytes : 0 }
    var usedRatio: Double { totalBytes == 0 ? 0 : Double(usedBytes) / Double(totalBytes) }
}

struct MemorySnapshot {
    var pressurePercent: Double?
    var usedPercent: Double?
    var appBytes: UInt64?
    var wiredBytes: UInt64?
    var compressedBytes: UInt64?
    var availableBytes: UInt64?
    var totalBytes: UInt64?
    var swapUsedBytes: UInt64?
    var swapTotalBytes: UInt64?
    var pageInBytesPerSecond: Double?
    var pageOutBytesPerSecond: Double?
    var topProcesses: [ProcessMetric] = []
}

struct CPUSnapshot {
    var totalPercent: Double?
    var corePercents: [Double] = []
    var loadAverage: (Double, Double, Double)?
    var temperatureCelsius: Double?
    var thermalState: ProcessInfo.ThermalState = .nominal
    var topProcesses: [ProcessMetric] = []
}

struct NetworkSnapshot {
    var downloadBytesPerSecond: Double?
    var uploadBytesPerSecond: Double?
    var downloadTotal: UInt64?
    var uploadTotal: UInt64?
    var interfaces: [NetworkInterfaceMetric] = []
}

struct DiskSnapshot {
    var readBytesPerSecond: Double?
    var writeBytesPerSecond: Double?
    var volumes: [DiskVolumeMetric] = []
}

struct GPUSnapshot {
    var name: String?
    var utilizationPercent: Double?
    var rendererPercent: Double?
    var tilerPercent: Double?
    var usedMemoryBytes: UInt64?
    var allocatedMemoryBytes: UInt64?
}

struct MetricsSnapshot {
    var timestamp: Date = Date()
    var memory = MemorySnapshot()
    var cpu = CPUSnapshot()
    var network = NetworkSnapshot()
    var disk = DiskSnapshot()
    var gpu = GPUSnapshot()

    static let empty = MetricsSnapshot()
}

struct HistoryPoint: Identifiable {
    let id = UUID()
    let date: Date
    let value: Double
}
