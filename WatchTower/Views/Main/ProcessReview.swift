import SwiftUI

extension ProcessComparisons.Match {
    var status: String? {
        switch self {
        case .pending: return "采集中"
        case .missing: return "当前未找到"
        case .unreadable: return "无法确认"
        case .replaced: return "原进程已结束"
        case .found: return nil
        }
    }
}

struct ProcessComparisonText {
    let historical: String
    let current: String
    let difference: String
    let canLocate: Bool

    init(tab: MetricTab, recorded: Double, match: ProcessComparisons.Match) {
        let cpu = tab == .cpu
        let live: Double?
        if case let .found(row) = match {
            live = cpu ? row.cpuPercent : row.memoryBytes.map({ Double($0) })
            canLocate = true
        } else {
            live = nil
            canLocate = false
        }
        let useKB = !cpu && max(recorded, live ?? 0) < 1_048_576
        func formatted(_ value: Double, delta: Bool = false) -> String {
            if cpu {
                let number = value > 0 && value < 0.05 ? "<0.1" : String(format: "%.1f", value)
                return number + (delta ? " 个百分点" : "%")
            }
            let amount = value / (useKB ? 1024 : 1_048_576)
            let number = amount > 0 && amount < 0.1 ? "<0.1" : String(format: "%.1f", amount)
            return (number.hasSuffix(".0") ? String(number.dropLast(2)) : number) + (useKB ? " KB" : " MB")
        }
        historical = formatted(recorded)
        if let live {
            current = formatted(live)
            let delta = live - recorded
            difference = delta == 0 ? "持平" : (delta > 0 ? "多 " : "少 ") + formatted(abs(delta), delta: true)
        } else {
            current = "—"
            difference = match.status ?? (cpu ? "采集中" : "无法确认")
        }
    }
}

struct ProcessReview: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var metrics: MetricsStore
    let tab: MetricTab
    let frame: ProcessHistory.Frame
    let summary: Bool
    @State private var expanded: Set<Int> = [0]

    var body: some View {
        let apps = frame.rankings.applications(for: tab)
        let targets = Set(apps.indices.filter { expanded.contains($0) }.flatMap { apps[$0].children.map(\.id.pid) })
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("当时的应用排行", systemImage: "list.number").font(.headline)
                Text(frame.time, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
                    .foregroundStyle(palette.accent).fontWeight(.medium)
                Spacer()
                Text(tab == .cpu ? "按单核计 · 100% 为一核" : "驻留内存")
                    .foregroundStyle(palette.secondaryText)
            }
            if summary {
                Text("进程值取自标注时刻，系统曲线显示分钟均值和峰值。")
                    .foregroundStyle(palette.secondaryText)
            }
            if apps.isEmpty {
                Text(tab == .cpu && !frame.rankings.memory.isEmpty
                     ? "当时 CPU 正在采集，需要两次连续读数。" : "当时无法读取进程信息。")
                    .foregroundStyle(palette.secondaryText)
            } else {
                ForEach(apps.indices, id: \.self) { index in
                    let app = apps[index]
                    Button {
                        if !expanded.insert(index).inserted { expanded.remove(index) }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: expanded.contains(index) ? "chevron.down" : "chevron.right")
                                .font(.caption).frame(width: 12).foregroundStyle(palette.secondaryText)
                            Text("\(index + 1)").font(.caption).foregroundStyle(palette.secondaryText)
                            Text(app.name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(tab == .cpu ? String(format: "%.1f%%", app.value) : ByteFormat.memory(UInt64(app.value)))
                        }
                        .fontWeight(.medium)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(expanded.contains(index) ? "已展开" : "已折叠")
                    if expanded.contains(index) {
                        ProcessComparisonTable(tab: tab, processes: app.children)
                    }
                    if index != apps.count - 1 { Divider() }
                }
                Text("每个应用最多显示 3 个高占用进程，已计入应用合计。")
                    .font(.caption).foregroundStyle(palette.secondaryText)
            }
        }
        .background {
            if !targets.isEmpty {
                MetricWindowObserver(store: metrics, consumer: .compare(targets))
            }
        }
        .font(.callout)
        .monospacedDigit()
        .padding(12)
        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct ProcessComparisonTable: View {
    @EnvironmentObject private var metrics: MetricsStore
    @EnvironmentObject private var list: ProcessListState
    @Environment(\.palette) private var palette
    @Environment(\.openWindow) private var openWindow
    let tab: MetricTab
    let processes: [RecordedRankings.Process]

    var body: some View {
        Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 8) {
            GridRow {
                Text("进程 · PID").frame(maxWidth: .infinity, alignment: .leading)
                Text("当时")
                HStack(spacing: 4) {
                    Text("当前")
                    Text(metrics.snapshot.timestamp, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
                }
                Text("变化")
                Text("操作")
            }
            .foregroundStyle(palette.secondaryText)
            ForEach(processes) { process in
                let match = metrics.snapshot.comparisons?.match(process.id) ?? .pending
                let values = ProcessComparisonText(tab: tab, recorded: process.value, match: match)
                GridRow {
                    HStack(spacing: 5) {
                        Text(process.name).truncationMode(.middle).help(process.name)
                        Text(String(process.id.pid)).foregroundStyle(palette.secondaryText).fixedSize()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(values.historical)
                    Text(values.current)
                    Text(values.difference)
                    if values.canLocate {
                        Button("查看实时进程") {
                            list.locate(process.id, after: metrics.sampleSequence, byCPU: tab == .cpu)
                            openWindow(id: "processes")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(palette.accent)
                    } else {
                        Text("—").foregroundStyle(palette.secondaryText)
                    }
                }
            }
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .padding(10)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 8))
    }
}
