import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ThemePalette { ThemePalette.resolve(colorScheme) }

    var body: some View {
        Form {
            Section("外观") {
                Picker("主题", selection: $settings.themeMode) {
                    ForEach(ThemeMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("采样") {
                Picker("刷新间隔", selection: $settings.refreshInterval) {
                    ForEach(RefreshInterval.allCases) { interval in
                        Text(interval.title).tag(interval)
                    }
                }
            }

            Section("菜单栏") {
                Picker("显示内容", selection: $settings.menuBarDisplay) {
                    ForEach(MenuBarDisplayMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
            }

            Section("启动") {
                Toggle("登录时启动", isOn: $settings.launchAtLogin)
            }
        }
        .formStyle(.grouped)
        .padding(12)
        .frame(width: 420, height: 320)
        .background(palette.background)
        .themeAware()
        .preferredColorScheme(settings.themeMode.colorScheme)
        .onAppear {
            settings.applyAppearance()
        }
    }
}
