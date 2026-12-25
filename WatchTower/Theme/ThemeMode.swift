import AppKit
import SwiftUI

enum ThemeMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "亮色"
        case .dark: return "暗色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

enum MenuBarDisplayMode: String, CaseIterable, Identifiable {
    case icon
    case cpu
    case memory

    var id: String { rawValue }

    var title: String {
        switch self {
        case .icon: return "仅图标"
        case .cpu: return "CPU%"
        case .memory: return "内存%"
        }
    }
}

extension MenuBarDisplayMode {
    func label(for snapshot: MetricsSnapshot) -> String {
        switch self {
        case .icon: return ""
        case .cpu: return ByteFormat.percent(snapshot.cpu.totalPercent)
        case .memory: return ByteFormat.percent(snapshot.memory.usedPercent)
        }
    }
}

enum RefreshInterval: Double, CaseIterable, Identifiable {
    case oneSecond = 1
    case twoSeconds = 2

    var id: Double { rawValue }

    var title: String {
        switch self {
        case .oneSecond: return "1 秒"
        case .twoSeconds: return "2 秒"
        }
    }
}
