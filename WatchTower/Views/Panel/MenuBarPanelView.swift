import SwiftUI

struct MenuBarPanelView: View {
    @EnvironmentObject private var metrics: MetricsStore
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ThemePalette { ThemePalette.resolve(colorScheme) }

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
                    openWindow(id: "main")
                } label: {
                    Image(systemName: "macwindow")
                        .foregroundStyle(palette.secondaryText)
                }
                .buttonStyle(.plain)
                .help("打开主窗口")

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
        .onAppear {
            settings.applyAppearance()
            metrics.setConsumerVisible(true)
        }
        .onDisappear {
            metrics.setConsumerVisible(false)
        }
    }
}
