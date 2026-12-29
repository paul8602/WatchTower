import SwiftUI

struct MainWindowView: View {
    @EnvironmentObject private var metrics: MetricsStore
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openWindow) private var openWindow

    private var palette: ThemePalette { ThemePalette.resolve(colorScheme) }

    @StateObject private var navigation: WindowNavigation
    private var tab: MetricTab { navigation.tab }

    init(router: MainWindowRouter, initialValue: String? = nil) {
        _navigation = StateObject(wrappedValue: WindowNavigation(router: router, initialValue: initialValue))
    }

    var body: some View {
        NavigationSplitView {
            List(MetricTab.allCases, selection: $navigation.tab) { item in
                Label(item.title, systemImage: item.symbol)
                    .tag(item)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180)
            .listStyle(.sidebar)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    let events = metrics.incidents.events(for: tab)
                    if tab == .cpu || tab == .memory || metrics.recording != nil {
                        RecordingControl()
                    }
                    HistoryChartView(tab: tab, timeline: metrics.history.timeline(for: tab),
                                     incidents: events, history: metrics.processHistory,
                                     initialTime: events.first { $0.id == navigation.incidentID }?.reviewTime)
                    HStack {
                        Label("实时监控", systemImage: "waveform.path.ecg")
                            .font(.headline)
                        Spacer()
                        if let date = metrics.history.lastDate {
                            Text(date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
                                .monospacedDigit()
                                .foregroundStyle(palette.secondaryText)
                        }
                    }
                    MetricPageSwitcher(tab: tab, snapshot: metrics.snapshot, compact: false)
                }
                .padding(20)
            }
            // A menu request should reveal the chart even if this window was
            // scrolled down to the live process list for the same metric.
            .id(tab)
            .id(navigation.route)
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
        .background(MetricWindowObserver(store: metrics, tab: tab, compact: false, navigation: navigation))
    }
}
