import SwiftUI

struct LegendRow: View {
    @Environment(\.palette) private var palette

    let color: Color
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(palette.primaryText)
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(palette.primaryText)
                .monospacedDigit()
        }
    }
}

struct KeyValueRow: View {
    @Environment(\.palette) private var palette

    let title: String
    let value: String

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(palette.secondaryText)
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(palette.primaryText)
                .monospacedDigit()
        }
    }
}

struct ProcessRankingCard: View {
    @Environment(\.palette) private var palette
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var list: ProcessListState
    let rows: ArraySlice<ProcessMetric>
    let state: SampleState
    let showsCPU: Bool

    var body: some View {
        CardSection {
            HStack {
                Text("进程")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.accent)
                Spacer()
                Button {
                    list.showAll(byCPU: showsCPU)
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "processes")
                } label: {
                    HStack(spacing: 4) {
                        Text("查看全部进程")
                        Image(systemName: "arrow.up.right.square")
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.accent)
                .buttonStyle(.plain)
            }
            if rows.isEmpty {
                Text(state.emptyRankingLabel)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText)
            }
            ForEach(rows) { process in
                ProcessRowView(process: process, showsCPU: showsCPU)
            }
        }
    }
}

struct ProcessRowView: View {
    @Environment(\.palette) private var palette

    let process: ProcessMetric
    var showsCPU: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let icon = process.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                } else {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(palette.cardElevated)
                        .overlay(
                            Text(String(process.name.prefix(1)))
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(palette.secondaryText)
                        )
                }
            }
            .frame(width: 18, height: 18)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

            Text(process.name)
                .font(.system(size: 13))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
            Spacer()
            Text(showsCPU ? (process.cpuPercent.map { String(format: "%.1f%%", $0) } ?? "--") : ByteFormat.memory(process.memoryBytes))
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(palette.primaryText)
                .monospacedDigit()
        }
    }
}

struct UsageBarView: View {
    @Environment(\.palette) private var palette

    let progress: Double
    var tint: Color? = nil

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(palette.ringTrack)
                Capsule()
                    .fill(tint ?? palette.accent)
                    .frame(width: progress <= 0 ? 0 : max(6, proxy.size.width * min(max(progress, 0), 1)))
            }
        }
        .frame(height: 8)
    }
}

struct CardSection<Content: View>: View {
    @Environment(\.palette) private var palette
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(palette.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
