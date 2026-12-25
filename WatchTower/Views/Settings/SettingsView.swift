import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ThemePalette { ThemePalette.resolve(colorScheme) }

    @State private var showingRules = false
    @State private var draft: RuleDraft?

    var body: some View {
        VStack(spacing: 0) {
            Picker("设置类别", selection: $showingRules) {
                Text("通用").tag(false)
                Text("异常监控").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 260)
            .padding(.top, 16)

            if showingRules {
                AlertSettingsView(draft: Binding(
                    get: { draft ?? RuleDraft(settings.rules) },
                    set: { draft = $0 }
                ))
            } else {
                general
            }
        }
        .frame(width: 510, height: 590)
        .background(palette.background)
        .themeAware()
        .preferredColorScheme(settings.themeMode.colorScheme)
        .onChange(of: settings.rules) { _, _ in draft = nil }
        .onAppear {
            settings.applyAppearance()
            settings.refreshLoginStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            settings.refreshLoginStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            settings.refreshLoginStatus()
        }
    }

    private var general: some View {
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
                Toggle("登录时启动", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { settings.setLaunchAtLogin($0) }
                ))
                if let error = settings.loginError {
                    Text(error).foregroundStyle(palette.warning).fixedSize(horizontal: false, vertical: true)
                } else if settings.loginStatus == .requiresApproval {
                    Text("请在系统设置的“登录项”中允许瞭望塔登录时启动。")
                        .foregroundStyle(palette.secondaryText)
                } else if settings.loginStatus == .notFound {
                    Text("系统暂时找不到此应用的登录项。")
                        .foregroundStyle(palette.secondaryText)
                }
                if settings.loginStatus != .enabled && settings.loginStatus != .notRegistered || settings.loginError != nil {
                    Button("打开系统登录项设置") { SMAppService.openSystemSettingsLoginItems() }
                }
            }
        }
        .formStyle(.grouped)
    }
}
