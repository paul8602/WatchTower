import AppKit
import Combine
import Foundation
import ServiceManagement
import SwiftUI
import UserNotifications

struct LoginItemClient {
    let status: () -> SMAppService.Status
    let setEnabled: (Bool) throws -> Void

    static let system = LoginItemClient(status: { SMAppService.mainApp.status }) { enabled in
        if enabled { try SMAppService.mainApp.register() }
        else { try SMAppService.mainApp.unregister() }
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    private let defaults: UserDefaults
    private let login: LoginItemClient
    private let service: NotificationService
    private var notificationRevision = 0
    @Published private(set) var rules: AlertRules
    @Published private(set) var notificationsEnabled: Bool
    @Published private(set) var authorization: UNAuthorizationStatus = .notDetermined
    @Published private(set) var notificationError: String?
    @Published private(set) var requestingPermission = false

    @Published var themeMode: ThemeMode {
        didSet {
            defaults.set(themeMode.rawValue, forKey: Keys.theme)
            applyAppearance()
        }
    }
    @Published var refreshInterval: RefreshInterval {
        didSet { defaults.set(refreshInterval.rawValue, forKey: Keys.refresh) }
    }
    @Published var menuBarDisplay: MenuBarDisplayMode {
        didSet { defaults.set(menuBarDisplay.rawValue, forKey: Keys.menuBar) }
    }
    @Published private(set) var loginStatus: SMAppService.Status
    @Published private(set) var loginError: String?

    var launchAtLogin: Bool { loginStatus == .enabled }

    init(defaults: UserDefaults = .standard, login: LoginItemClient = .system,
         notifications: NotificationService = .system) {
        self.defaults = defaults
        self.login = login
        service = notifications
        notificationsEnabled = defaults.bool(forKey: Keys.notifications)
        if let data = defaults.data(forKey: Keys.rules),
           let stored = try? JSONDecoder().decode(AlertRules.self, from: data), stored.validationError == nil {
            rules = stored
        } else {
            rules = AlertRules()
        }
        themeMode = ThemeMode(rawValue: defaults.string(forKey: Keys.theme) ?? "") ?? .system
        refreshInterval = RefreshInterval(rawValue: defaults.double(forKey: Keys.refresh)) ?? .oneSecond
        menuBarDisplay = MenuBarDisplayMode(rawValue: defaults.string(forKey: Keys.menuBar) ?? "") ?? .icon
        loginStatus = login.status()
        applyAppearance()
    }

    @discardableResult
    func saveRules(_ value: AlertRules) -> Bool {
        guard value.validationError == nil, let data = try? JSONEncoder().encode(value) else { return false }
        defaults.set(data, forKey: Keys.rules)
        if rules != value { rules = value }
        return true
    }

    /// Only a deliberate Settings toggle may display the system prompt.
    func setNotifications(_ enabled: Bool) async {
        guard enabled != notificationsEnabled else { return }
        notificationRevision += 1
        let version = notificationRevision
        notificationError = nil
        requestingPermission = enabled
        defaults.set(enabled, forKey: Keys.notifications)
        notificationsEnabled = enabled
        guard enabled else { return }
        defer { if version == notificationRevision { requestingPermission = false } }
        var state = await service.status()
        guard version == notificationRevision else { return }
        if state == .notDetermined {
            do {
                _ = try await service.request()
                state = await service.status()
            } catch {
                if version == notificationRevision { notificationError = "无法申请通知权限，请关闭后重试。" }
                return
            }
        }
        if version == notificationRevision { authorization = state }
    }

    func refreshNotificationStatus() async {
        guard notificationsEnabled, !requestingPermission else { return }
        let version = notificationRevision
        let state = await service.status()
        if version == notificationRevision && authorization != state {
            authorization = state
            notificationError = nil
        }
    }

    func deliver(_ notice: IncidentNotice) async {
        guard notificationsEnabled, !requestingPermission else { return }
        let version = notificationRevision
        await refreshNotificationStatus()
        guard version == notificationRevision, authorization == .authorized else { return }
        do {
            try await service.deliver(notice)
        } catch {
            if version == notificationRevision { notificationError = "通知发送失败，异常已在应用内记录。" }
        }
    }

    func applyAppearance() {
        NSApp?.appearance = themeMode.nsAppearance
    }

    func refreshLoginStatus() {
        let status = login.status()
        if status != loginStatus {
            loginStatus = status
            loginError = nil
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        loginError = nil
        do {
            try login.setEnabled(enabled)
            refreshLoginStatus()
            if launchAtLogin != enabled && loginStatus != .requiresApproval {
                loginError = "系统未确认更改，请检查“登录项”设置。"
            }
        } catch {
            refreshLoginStatus()
            loginError = (enabled ? "无法开启登录启动。" : "无法关闭登录启动。") + error.localizedDescription
        }
    }

    private enum Keys {
        static let theme = "watchtower.theme"
        static let refresh = "watchtower.refresh"
        static let menuBar = "watchtower.menubar"
        static let rules = "watchtower.alertRules"
        static let notifications = "watchtower.notifications"
    }
}
