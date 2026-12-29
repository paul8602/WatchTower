import SwiftUI

struct MenuBarPanelView: View {
    @EnvironmentObject private var metrics: MetricsStore
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ThemePalette { ThemePalette.resolve(colorScheme) }

    let router: MainWindowRouter
    @State private var tab: MetricTab = .memory

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("瞭望塔")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                Spacer()
                let recent = metrics.incidents.events.sorted { $0.lastHigh > $1.lastHigh }.prefix(5)
                if !recent.isEmpty {
                    Menu {
                        ForEach(recent) { event in
                            Button {
                                NSApp.activate(ignoringOtherApps: true)
                                router.open(event.tab, incidentID: event.id) { value in
                                    openWindow(id: "main", value: value)
                                }
                            } label: {
                                Text(event.tab.title + " · " + event.reviewTime.formatted(.dateTime
                                    .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
                                     + " · " + event.peakLabel)
                            }
                        }
                    } label: {
                        Label("最近异常", systemImage: "exclamationmark.triangle")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .foregroundStyle(palette.warning)
                    .help("在主窗口定位异常时刻")
                }
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    router.open(tab) { value in
                        openWindow(id: "main", value: value)
                    }
                } label: {
                    Image(systemName: "macwindow").foregroundStyle(palette.secondaryText)
                }
                .buttonStyle(.plain)
                .help("打开\(tab.title)趋势")
                .accessibilityLabel("打开\(tab.title)趋势")

                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "settings")
                } label: {
                    Image(systemName: "gearshape")
                        .foregroundStyle(palette.secondaryText)
                }
                .buttonStyle(.plain)
                .help("设置")
            }

            RecordingControl(compact: true)

            ScrollView(showsIndicators: false) {
                MetricPageSwitcher(tab: tab, snapshot: metrics.snapshot, compact: true)
            }

            TabBarView(selection: $tab)
        }
        .padding(14)
        .frame(width: 360, height: 640)
        .background(palette.background)
        .themeAware()
        .preferredColorScheme(settings.themeMode.colorScheme)
        .background(MetricWindowObserver(store: metrics, tab: tab, compact: true))
    }
}
