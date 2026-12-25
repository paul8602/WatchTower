import Foundation
import Combine
import UserNotifications

/// Only an incident ID, metric and timestamp cross this boundary.
struct NotificationService {
    let status: @MainActor () async -> UNAuthorizationStatus
    let request: @MainActor () async throws -> Bool
    let deliver: @MainActor (IncidentNotice) async throws -> Void

    static let system = NotificationService(
        status: { await UNUserNotificationCenter.current().notificationSettings().authorizationStatus },
        request: { try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) },
        deliver: { notice in
            let content = UNMutableNotificationContent()
            content.title = notice.tab == .cpu ? "CPU 持续高占用" : "内存压力升高"
            let time = notice.time.formatted(date: .omitted, time: .standard)
            content.body = "\(time) · 可在瞭望塔的\(notice.tab.title)趋势中查看异常详情。"
            let request = UNNotificationRequest(identifier: notice.id.uuidString, content: content, trigger: nil)
            try await UNUserNotificationCenter.current().add(request)
        }
    )
}

extension SettingsStore {
    /// The app owns one connection regardless of how many windows are open.
    func connectAlerts(to metrics: MetricsStore) -> AnyCancellable {
        metrics.onNotice = { [weak self] notice in
            Task { @MainActor in await self?.deliver(notice) }
        }
        return $rules.combineLatest($notificationsEnabled, $authorization, $requestingPermission)
            .sink { [weak metrics] rules, enabled, status, busy in
                metrics?.configureAlerts(rules, notifications: enabled && status == .authorized && !busy)
            }
    }
}
