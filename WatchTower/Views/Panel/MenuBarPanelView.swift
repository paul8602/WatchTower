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
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    router.open(tab) { value in
                        openWindow(id: "main", value: value)
                    }
                } label: {
                    HStack(spacing: 6) {
                        let count = metrics.incidents.events(for: tab).count
                        if count > 0 {
                            Text("\(count) 条异常").font(.caption).foregroundStyle(palette.warning)
                        }
                        Image(systemName: "macwindow").foregroundStyle(palette.secondaryText)
                    }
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
