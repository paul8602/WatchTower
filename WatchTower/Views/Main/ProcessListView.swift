import SwiftUI

// Table columns need comparable keys. Keep unavailable counters distinct from zero
// and put them last in either sort direction.
extension ProcessListEntry {
    var cpuSort: Double { cpuPercent ?? 0 }
    var memorySort: UInt64 { memoryBytes ?? 0 }
}

@MainActor
final class ProcessListState: ObservableObject {
    @Published var query = ""
    @Published var order = [KeyPathComparator(\ProcessListEntry.memorySort, order: .reverse)]

    func showAll(byCPU: Bool) {
        query = ""
        order = byCPU ? [KeyPathComparator(\.cpuSort, order: .reverse)]
                      : [KeyPathComparator(\.memorySort, order: .reverse)]
    }

    func rows(in entries: [ProcessListEntry]) -> [ProcessListEntry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = term.isEmpty ? entries : entries.filter {
            $0.name.localizedStandardContains(term) || String($0.pid).contains(term)
                || $0.application?.localizedStandardContains(term) == true
        }
        let key = order.first?.keyPath
        return matches.sorted { a, b in
            if key == \ProcessListEntry.cpuSort, (a.cpuPercent == nil) != (b.cpuPercent == nil) {
                return a.cpuPercent != nil
            }
            if key == \ProcessListEntry.memorySort, (a.memoryBytes == nil) != (b.memoryBytes == nil) {
                return a.memoryBytes != nil
            }
            for comparator in order {
                let result = comparator.compare(a, b)
                if result != .orderedSame { return result == .orderedAscending }
            }
            return a.pid < b.pid
        }
    }
}

struct ProcessListView: View {
    @EnvironmentObject private var metrics: MetricsStore
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var list: ProcessListState
    @State private var selection: ProcessListEntry.ID?

    var body: some View {
        let entries = metrics.snapshot.allProcesses
        let total = entries?.count ?? 0
        let rows = list.rows(in: entries ?? [])
        VStack(spacing: 0) {
            Group {
                if entries == nil {
                    ProgressView("正在读取进程")
                } else if total == 0 {
                    ContentUnavailableView("无法读取进程", systemImage: "exclamationmark.triangle")
                } else if rows.isEmpty {
                    ContentUnavailableView.search(text: list.query)
                } else {
                    processTable(rows)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Text(rows.count == total ? "共 \(total) 个进程" : "匹配 \(rows.count) / \(total) 个进程")
                    .monospacedDigit()
                Spacer()
                Text("CPU 按单核计算，— 表示采集中或无法读取")
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
        }
        .frame(minWidth: 560, minHeight: 320)
        .searchable(text: $list.query, placement: .toolbar, prompt: "进程名称或 PID")
        .preferredColorScheme(settings.themeMode.colorScheme)
        .background(MetricWindowObserver(store: metrics, consumer: .processList))
    }

    private func processTable(_ rows: [ProcessListEntry]) -> some View {
        Table(rows, selection: $selection, sortOrder: $list.order) {
            TableColumn("进程名称", value: \.name) { entry in
                HStack(spacing: 6) {
                    Text(entry.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(1)
                    if let app = entry.application, app != entry.name {
                        Text(app)
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                    }
                }
                .help(entry.name)
            }
            .width(min: 180, ideal: 360)
            TableColumn("PID", value: \.pid) { entry in
                Text(String(entry.pid)).monospacedDigit()
            }
            .width(min: 60, ideal: 75, max: 105)
            TableColumn("CPU", value: \.cpuSort) { entry in
                Text(entry.cpuPercent.map { String(format: "%.1f%%", $0) } ?? "—")
                    .monospacedDigit()
            }
            .width(min: 80, ideal: 95, max: 140)
            TableColumn("驻留内存", value: \.memorySort) { entry in
                Text(entry.memoryBytes.map { ByteFormat.memory($0) } ?? "—")
                    .monospacedDigit()
            }
            .width(min: 90, ideal: 115, max: 160)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
    }
}
