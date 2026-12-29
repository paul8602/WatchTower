import AppKit
import SwiftUI
import Combine
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let metrics = MetricsStore()
    let router = MainWindowRouter()
    lazy var settings = SettingsStore()
    private var refreshObserver: AnyCancellable?
    private var alertObserver: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        alertObserver = settings.connectAlerts(to: metrics)
        Task { await settings.refreshNotificationStatus() }
        refreshObserver = settings.$refreshInterval.removeDuplicates().sink { [weak self] interval in
            self?.metrics.start(interval: interval.rawValue)
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        alertObserver = nil
        refreshObserver = nil
        metrics.shutdown()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Task { await settings.refreshNotificationStatus() }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner]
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
    @StateObject private var processList = ProcessListState()

    var body: some Scene {
        WindowGroup("瞭望塔", id: "main", for: String.self) { value in
            MainWindowView(router: appDelegate.router, initialValue: value.wrappedValue)
                .environmentObject(processList)
                .environmentObject(appDelegate.metrics)
                .environmentObject(appDelegate.settings)
        }
        .defaultSize(width: 960, height: 680)

        MenuBarExtra {
            MenuBarPanelView(router: appDelegate.router)
                .environmentObject(processList)
                .environmentObject(appDelegate.metrics)
                .environmentObject(appDelegate.settings)
        } label: {
            MenuBarLabel(settings: appDelegate.settings, metrics: appDelegate.metrics)
        }
        .menuBarExtraStyle(.window)

        Window("全部进程", id: "processes") {
            ProcessListView()
                .environmentObject(processList)
                .environmentObject(appDelegate.metrics)
                .environmentObject(appDelegate.settings)
        }
        .defaultSize(width: 780, height: 560)

        Window("设置", id: "settings") {
            SettingsView()
                .environmentObject(appDelegate.settings)
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView()
                .environmentObject(appDelegate.settings)
        }
    }
}

private struct MenuBarLabel: View {
    @ObservedObject var settings: SettingsStore
    let metrics: MetricsStore

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "binoculars.fill")
            if settings.menuBarDisplay != .icon {
                MenuBarValue(metrics: metrics, mode: settings.menuBarDisplay)
            }
        }
    }
}

private struct MenuBarValue: View {
    @ObservedObject var metrics: MetricsStore
    let mode: MenuBarDisplayMode

    var body: some View {
        let snapshot = metrics.snapshot
        Text(mode.label(for: snapshot))
            .monospacedDigit()
    }
}
