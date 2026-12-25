import AppKit
import Combine
import Foundation
import ServiceManagement
import SwiftUI

@MainActor
final class SettingsStore: ObservableObject {
    @Published var themeMode: ThemeMode {
        didSet {
            UserDefaults.standard.set(themeMode.rawValue, forKey: Keys.theme)
            applyAppearance()
        }
    }

    @Published var refreshInterval: RefreshInterval {
        didSet { UserDefaults.standard.set(refreshInterval.rawValue, forKey: Keys.refresh) }
    }

    @Published var menuBarDisplay: MenuBarDisplayMode {
        didSet { UserDefaults.standard.set(menuBarDisplay.rawValue, forKey: Keys.menuBar) }
    }

    @Published var launchAtLogin: Bool {
        didSet {
            UserDefaults.standard.set(launchAtLogin, forKey: Keys.launchAtLogin)
            updateLaunchAtLogin()
        }
    }

    init() {
        let defaults = UserDefaults.standard
        themeMode = ThemeMode(rawValue: defaults.string(forKey: Keys.theme) ?? "") ?? .system
        let storedInterval = defaults.double(forKey: Keys.refresh)
        refreshInterval = RefreshInterval(rawValue: storedInterval == 0 ? 1 : storedInterval) ?? .oneSecond
        menuBarDisplay = MenuBarDisplayMode(rawValue: defaults.string(forKey: Keys.menuBar) ?? "") ?? .icon
        launchAtLogin = defaults.bool(forKey: Keys.launchAtLogin)
        applyAppearance()
    }

    func applyAppearance() {
        NSApp.appearance = themeMode.nsAppearance
    }

    private func updateLaunchAtLogin() {
        do {
            if launchAtLogin {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Keep the toggle state; registration can fail for unsigned local builds.
        }
    }

    private enum Keys {
        static let theme = "watchtower.theme"
        static let refresh = "watchtower.refresh"
        static let menuBar = "watchtower.menubar"
        static let launchAtLogin = "watchtower.launchAtLogin"
    }
}
