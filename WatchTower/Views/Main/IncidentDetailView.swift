import SwiftUI

extension Incident {
    var statusLabel: String {
        if !active { return "已恢复" }
        return interrupted ? "等待确认" : "持续中"
    }

    var reviewTime: Date { ranking?.time ?? lastHigh }
}

struct IncidentDetailView: View {
    @EnvironmentObject private var list: ProcessListState
    @Environment(\.openWindow) private var openWindow
    @Environment(\.palette) private var palette
    let incident: Incident

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label(incident.tab.title + " 异常", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline).foregroundStyle(palette.warning)
                Text(incident.statusLabel).font(.callout).foregroundStyle(palette.secondaryText)
                Spacer()
                Text(incident.tab == .cpu ? "全机峰值" : "最高压力")
                    .foregroundStyle(palette.secondaryText)
                Text(incident.peakLabel).font(.system(size: 17, weight: .semibold, design: .rounded))
            }
            HStack {
                Text(incident.start, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
                Text("–")
                Text(incident.lastHigh, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
                if incident.clipped { Text("仅显示最近 1 小时").font(.caption) }
                Spacer()
                Text(incident.ruleLabel)
            }
            .font(.callout).foregroundStyle(palette.secondaryText)
            Divider()
            if let ranking = incident.ranking {
                HStack(spacing: 8) {
                    Text("同期应用排行").fontWeight(.medium)
                    Text(ranking.time, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
                        .foregroundStyle(palette.secondaryText)
                    Spacer()
                    Text(incident.tab == .cpu ? "CPU · 单核 100%" : "驻留内存")
                        .font(.caption).foregroundStyle(palette.secondaryText)
                }
                ForEach(Array(ranking.rows.enumerated()), id: \.offset) { index, row in
                    HStack(spacing: 8) {
                        Text("\(index + 1)").font(.caption).foregroundStyle(palette.secondaryText).frame(width: 15)
                        Text(row.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(incident.tab == .cpu ? ByteFormat.percent(row.cpuPercent) : ByteFormat.memory(row.residentBytes))
                            .fontWeight(.medium)
                        Button("查找同名进程") {
                            list.search(name: row.name, byCPU: incident.tab == .cpu)
                            openWindow(id: "processes")
                        }
                        .buttonStyle(.borderless)
                        .help("只按名称搜索，无法确认是否是当时的进程")
                    }
                }
            } else {
                Label("该时段无排行记录", systemImage: "list.bullet")
                    .foregroundStyle(palette.secondaryText)
            }
        }
        .monospacedDigit()
        .padding(14)
        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct IncidentPicker: View {
    @Environment(\.palette) private var palette
    let incidents: [Incident]
    let selected: UUID?
    let select: (Incident) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Label("异常记录 \(incidents.count)", systemImage: "exclamationmark.triangle")
                .fontWeight(.medium).foregroundStyle(palette.warning)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(incidents.reversed()) { item in
                        Button { select(item) } label: {
                            HStack(spacing: 5) {
                                if item.active { Circle().fill(palette.warning).frame(width: 6, height: 6) }
                                Text(item.start, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
                                Text(item.peakLabel).fontWeight(.medium)
                            }
                            .monospacedDigit().padding(.horizontal, 9).padding(.vertical, 5)
                            .foregroundStyle(selected == item.id ? palette.warning : palette.primaryText)
                            .background(selected == item.id ? palette.warning.opacity(0.14) : palette.tabBar,
                                        in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                        .help("查看\(item.tab.title)异常与同期应用排行")
                        .accessibilityAddTraits(selected == item.id ? .isSelected : [])
                    }
                }
            }
            .frame(height: 30)
        }
        .font(.callout)
    }
}
