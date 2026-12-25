import AppKit
import UserNotifications
import XCTest
@testable import WatchTower

@MainActor
private final class TestNotifications {
    var status = UNAuthorizationStatus.notDetermined
    var grants = true
    var shouldFail = false
    var checks = 0
    var requests = 0
    var sent: [IncidentNotice] = []

    var service: NotificationService {
        NotificationService(status: {
            self.checks += 1
            return self.status
        }, request: {
            self.requests += 1
            self.status = self.grants ? .authorized : .denied
            return self.grants
        }, deliver: { notice in
            self.sent.append(notice)
            if self.shouldFail { throw NSError(domain: "test", code: 1) }
        })
    }
}

final class AlertSettingsTests: XCTestCase {
    private func isolatedDefaults() -> UserDefaults {
        let name = "app.watchtower.tests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testBlankMalformedAndOutOfRangeFieldsAreRejected() {
        let defaults = AlertRules()
        for key in [\RuleDraft.cpu, \.record, \.notify] {
            for invalid in ["", " ", "-1", "0", "1.2", "x", "999999999999999999999999999999999"] {
                var draft = RuleDraft(defaults)
                draft[keyPath: key] = invalid
                XCTAssertNil(draft.validated)
                XCTAssertNotNil(draft.error)
            }
        }
        var draft = RuleDraft(defaults)
        draft.cpu = "101"
        XCTAssertNil(draft.validated)
        draft.cpu = "100"
        draft.notify = "9"
        XCTAssertNil(draft.validated)
        draft.notify = "10"
        XCTAssertEqual(draft.validated, AlertRules(cpuPercent: 100, recordSeconds: 10, notifySeconds: 10))
        draft.notify = "3601"
        XCTAssertNil(draft.validated)
        draft.record = "3601"
        XCTAssertNil(draft.validated)
        draft.record = "1"
        draft.notify = "3600"
        draft.cpu = "1"
        XCTAssertNotNil(draft.validated)
    }

    @MainActor
    func testOnlyValidPreferencesSurviveRestartAndReset() async {
        let defaults = isolatedDefaults()
        let service = TestNotifications()
        let settings = SettingsStore(defaults: defaults, notifications: service.service)
        XCTAssertEqual(settings.rules, AlertRules())
        XCTAssertFalse(settings.notificationsEnabled)
        let custom = AlertRules(cpuPercent: 74, recordSeconds: 3, notifySeconds: 20, pressure: .critical)
        XCTAssertTrue(settings.saveRules(custom))
        XCTAssertFalse(settings.saveRules(AlertRules(recordSeconds: 70, notifySeconds: 40)))
        XCTAssertEqual(settings.rules, custom)
        await settings.setNotifications(true)
        let reopened = SettingsStore(defaults: defaults, notifications: service.service)
        XCTAssertEqual(reopened.rules, custom)
        XCTAssertTrue(reopened.notificationsEnabled)
        await reopened.refreshNotificationStatus()
        XCTAssertEqual(service.requests, 1)
        XCTAssertTrue(reopened.saveRules(AlertRules()))
        XCTAssertEqual(SettingsStore(defaults: defaults, notifications: service.service).rules, AlertRules())
        XCTAssertTrue(reopened.notificationsEnabled)
        let fresh = MetricsStore()
        XCTAssertTrue(fresh.incidents.events.isEmpty)
        XCTAssertNil(fresh.history.lastDate)
    }

    @MainActor
    private func feed(_ store: MetricsStore, seconds: ClosedRange<Int>, cpu: Double, memory: MemoryPressure = .normal) {
        for t in seconds {
            var frame = MetricsSnapshot(timestamp: Date(timeIntervalSince1970: Double(t)))
            frame.cpu.totalPercent = cpu
            frame.memory.pressure = memory
            store.apply(frame)
        }
    }

    @MainActor
    func testOffDeniedAllowedProduceZeroZeroOneAndAlwaysRecord() async {
        for mode in 0...2 {
            let system = TestNotifications()
            system.grants = mode == 2
            let settings = SettingsStore(defaults: isolatedDefaults(), notifications: system.service)
            let store = MetricsStore()
            let token = settings.connectAlerts(to: store)
            await settings.refreshNotificationStatus()
            XCTAssertEqual(system.checks, 0)
            XCTAssertEqual(system.requests, 0)
            if mode > 0 { await settings.setNotifications(true) }
            let panel = UUID()
            for second in 0...120 {
                store.updateConsumer(id: panel, tab: second.isMultiple(of: 2) ? .cpu : nil, compact: true)
                feed(store, seconds: second...second, cpu: 97)
            }
            try? await Task.sleep(for: .milliseconds(25))
            XCTAssertEqual(store.incidents.events.count, 1)
            XCTAssertEqual(system.requests, mode == 0 ? 0 : 1)
            XCTAssertEqual(system.sent.count, mode == 2 ? 1 : 0)
            if mode == 2 {
                XCTAssertEqual(system.sent.first?.time.timeIntervalSince1970, 60)
                XCTAssertEqual(system.sent.first?.id, store.incidents.events.first?.id)
            } else if mode == 1 {
                XCTAssertEqual(settings.authorization, .denied)
            }
            token.cancel()
            store.shutdown()
        }
    }

    @MainActor
    func testEnablingOrTogglingDuringAnEventDoesNotReplayIt() async {
        let system = TestNotifications()
        let settings = SettingsStore(defaults: isolatedDefaults(), notifications: system.service)
        let store = MetricsStore()
        let token = settings.connectAlerts(to: store)
        defer { token.cancel() }
        feed(store, seconds: 0...15, cpu: 96, memory: .warning)
        await settings.setNotifications(true)
        settings.saveRules(AlertRules(cpuPercent: 75, recordSeconds: 2, notifySeconds: 4))
        feed(store, seconds: 16...75, cpu: 85, memory: .critical)
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(system.sent.isEmpty)
        XCTAssertEqual(store.incidents.events.count, 2)
        feed(store, seconds: 76...80, cpu: 0)
        feed(store, seconds: 81...85, cpu: 86, memory: .warning)
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(system.sent.count, 2)
        XCTAssertEqual(Set(system.sent.map(\.tab)), [.memory, .cpu])
        await settings.setNotifications(false)
        await settings.setNotifications(true)
        feed(store, seconds: 86...95, cpu: 98, memory: .critical)
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(system.sent.count, 2)
        XCTAssertEqual(system.requests, 1)
        XCTAssertEqual(store.incidents.events.count, 4)
    }

    @MainActor
    func testRevocationIsCheckedBeforeSendingAndDeliveryFailureNeverRetries() async {
        let system = TestNotifications()
        let settings = SettingsStore(defaults: isolatedDefaults(), notifications: system.service)
        let store = MetricsStore()
        let token = settings.connectAlerts(to: store)
        defer { token.cancel() }
        await settings.setNotifications(true)
        feed(store, seconds: 0...45, cpu: 99)
        system.status = .denied
        feed(store, seconds: 46...61, cpu: 99)
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(settings.authorization, .denied)
        XCTAssertTrue(system.sent.isEmpty)
        system.status = .authorized
        await settings.refreshNotificationStatus()
        feed(store, seconds: 62...66, cpu: 97)
        feed(store, seconds: 67...70, cpu: 3)
        system.shouldFail = true
        feed(store, seconds: 71...141, cpu: 92)
        try? await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(system.sent.count, 1)
        XCTAssertEqual(system.sent.first?.time.timeIntervalSince1970, 131)
        XCTAssertEqual(system.requests, 1)
        XCTAssertNotNil(settings.notificationError)
        XCTAssertEqual(store.incidents.events.count, 2)
    }
}
