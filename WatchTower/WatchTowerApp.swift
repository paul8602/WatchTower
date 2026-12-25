import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }
}

@main
struct WatchTowerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var metrics = MetricsStore()
    @StateObject private var settings = SettingsStore()

    var body: some Scene {
        WindowGroup("瞭望塔", id: "main") {
            MainWindowView()
                .environmentObject(metrics)
                .environmentObject(settings)
        }
        .defaultSize(width: 960, height: 680)

        MenuBarExtra {
            MenuBarPanelView()
                .environmentObject(metrics)
                .environmentObject(settings)
        } label: {
            menuBarLabel
        }
        .menuBarExtraStyle(.window)

        Window("设置", id: "settings") {
            SettingsView()
                .environmentObject(settings)
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView()
                .environmentObject(settings)
        }
    }

    @ViewBuilder
    private var menuBarLabel: some View {
        HStack(spacing: 4) {
            Image(systemName: "binoculars.fill")
            switch settings.menuBarDisplay {
            case .icon:
                EmptyView()
            case .cpu:
                Text(ByteFormat.percent(metrics.snapshot.cpu.totalPercent))
                    .monospacedDigit()
            case .memory:
                Text(ByteFormat.percent(metrics.snapshot.memory.usedPercent))
                    .monospacedDigit()
            }
        }
        .onAppear {
            settings.applyAppearance()
            metrics.start(interval: settings.refreshInterval.rawValue)
        }
        .onChange(of: settings.refreshInterval) { _, newValue in
            metrics.updateInterval(newValue.rawValue)
        }
        .onChange(of: settings.themeMode) { _, _ in
            settings.applyAppearance()
        }
    }
}
