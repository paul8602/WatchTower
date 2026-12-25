import SwiftUI

struct MainWindowView: View {
    @EnvironmentObject private var metrics: MetricsStore
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openWindow) private var openWindow

    private var palette: ThemePalette { ThemePalette.resolve(colorScheme) }

    @State private var tab: MetricTab = .memory

    var body: some View {
        NavigationSplitView {
            List(MetricTab.allCases, selection: $tab) { item in
                Label(item.title, systemImage: item.symbol)
                    .tag(item)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180)
            .listStyle(.sidebar)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    MetricPageSwitcher(tab: tab, snapshot: metrics.snapshot, compact: false)
                    historySection
                }
                .padding(20)
            }
            .background(palette.background)
            .navigationTitle(tab.title)
            .themeAware()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        openWindow(id: "settings")
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .help("设置")
                }
            }
        }
        .frame(minWidth: 860, minHeight: 620)
        .preferredColorScheme(settings.themeMode.colorScheme)
        .themeAware()
        .onAppear {
            settings.applyAppearance()
            metrics.start(interval: settings.refreshInterval.rawValue)
            metrics.setConsumerVisible(true)
        }
        .onDisappear {
            metrics.setConsumerVisible(false)
        }
    }

    @ViewBuilder
    private var historySection: some View {
        switch tab {
        case .cpu:
            HistoryChartView(title: "CPU 历史", points: metrics.cpuHistory, tint: palette.success)
        case .memory:
            HistoryChartView(title: "内存历史", points: metrics.memoryHistory, tint: palette.accent)
        case .network:
            HistoryChartView(title: "网络吞吐历史", points: metrics.networkHistory, tint: palette.wiredMemory) { value in
                ByteFormat.rate(value)
            }
        case .disk:
            HistoryChartView(title: "磁盘吞吐历史", points: metrics.diskHistory, tint: palette.warning) { value in
                ByteFormat.rate(value)
            }
        case .gpu:
            HistoryChartView(title: "GPU 历史", points: metrics.gpuHistory, tint: palette.warning)
        }
    }
}
