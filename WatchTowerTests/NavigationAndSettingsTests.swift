import AppKit
import ServiceManagement
import XCTest
@testable import WatchTower

private final class NavigationWindow: NSWindow {
    var presentations = 0
    override func makeKeyAndOrderFront(_ sender: Any?) { presentations += 1 }
}

final class NavigationAndSettingsTests: XCTestCase {
    @MainActor
    func testAllFiveTabsRouteToNewOrMostRecentWindowOnly() {
        _ = NSApplication.shared
        for tab in MetricTab.allCases {
            let router = MainWindowRouter()
            var newValues: [String] = []
            router.open(tab) { newValues.append($0) }
            XCTAssertEqual(newValues, [tab.rawValue])
            let main = WindowNavigation(router: router, initialValue: newValues.first)
            let other = WindowNavigation(router: router, initialValue: nil)
            XCTAssertEqual(main.tab, tab)
            XCTAssertEqual(other.tab, .memory)
            let first = NavigationWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
            let second = NavigationWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
            router.register(first, navigation: main)
            router.register(second, navigation: other)
            main.tab = .network
            other.tab = .disk
            router.focus(first)
            let initial = main.route
            router.open(tab) { _ in XCTFail("unwanted new window") }
            XCTAssertNotEqual(main.route, initial)
            XCTAssertEqual(first.presentations, 1)
            XCTAssertEqual(main.tab, tab)
            XCTAssertEqual(other.tab, .disk)
            router.focus(second)
            router.open(.cpu) { _ in XCTFail() }
            XCTAssertEqual(main.tab, tab)
            XCTAssertEqual(other.tab, .cpu)
            XCTAssertEqual(second.presentations, 1)
            router.unregister(second)
            router.open(.gpu) { _ in XCTFail() }
            XCTAssertEqual(main.tab, .gpu)
            router.unregister(first)
            router.open(tab) { newValues.append($0) }
            XCTAssertEqual(newValues, [tab.rawValue, tab.rawValue])
        }
    }

    @MainActor
    func testIncidentRouteCreatesOrRetargetsOnlyTheFocusedWindow() {
        _ = NSApplication.shared
        let router = MainWindowRouter()
        let id = UUID(), other = UUID()
        var value: String?
        router.open(.cpu, incidentID: id) { value = $0 }
        let first = WindowNavigation(router: router, initialValue: value)
        let second = WindowNavigation(router: router, initialValue: nil)
        XCTAssertEqual(first.tab, .cpu)
        XCTAssertEqual(first.incidentID, id)
        let a = NavigationWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        let b = NavigationWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        router.register(a, navigation: first)
        router.register(b, navigation: second)
        router.focus(b)
        router.open(.memory, incidentID: other) { _ in XCTFail() }
        XCTAssertEqual(first.incidentID, id)
        XCTAssertEqual(second.incidentID, other)
        XCTAssertEqual(b.presentations, 1)
        router.open(.memory) { _ in XCTFail() }
        XCTAssertNil(second.incidentID)
        first.tab = .memory
        XCTAssertNil(first.incidentID)
    }

    func testUnitsAndLiveMenuValues() {
        var frame = MetricsSnapshot.empty
        for tab in [MetricTab.cpu, .memory, .gpu] { XCTAssertEqual(tab.formatTrend(0), "0%") }
        for tab in [MetricTab.disk, .network] {
            XCTAssertEqual(tab.formatTrend(0), "0 B/s")
            XCTAssertEqual(tab.formatTrend(2048), "2 KB/s")
        }
        XCTAssertEqual(MenuBarDisplayMode.cpu.label(for: frame), "--")
        frame.cpu.totalPercent = 18
        frame.memory.usedPercent = 52
        XCTAssertEqual(MenuBarDisplayMode.icon.label(for: frame), "")
        XCTAssertEqual(MenuBarDisplayMode.cpu.label(for: frame), "18%")
        XCTAssertEqual(MenuBarDisplayMode.memory.label(for: frame), "52%")
        frame.cpu.totalPercent = 0
        XCTAssertEqual(MenuBarDisplayMode.cpu.label(for: frame), "0%")
        XCTAssertEqual(Set([SampleState.collecting, .unavailable, .ready].map(\.emptyRankingLabel)).count, 3)
    }

    func testColdStartAndFailedSamplesHaveDifferentPlaceholders() {
        let cold = MetricsSnapshot.empty
        let failed = MetricsSnapshot()
        XCTAssertEqual(cold.cpu.processState, .collecting)
        XCTAssertEqual(cold.memory.processState, .collecting)
        XCTAssertTrue(cold.gpu.collecting)
        XCTAssertEqual(failed.cpu.processState, .unavailable)
        XCTAssertEqual(failed.memory.processState, .unavailable)
        XCTAssertFalse(failed.gpu.collecting)
        XCTAssertNil(failed.gpu.utilizationPercent)
    }

    @MainActor
    func testFailedLoginRegistrationRevertsAndSystemStatusWins() {
        let name = "app.watchtower.tests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var status = SMAppService.Status.notRegistered
        var fail = true
        var attempts = 0
        let client = LoginItemClient(status: { status }, setEnabled: { enabled in
            attempts += 1
            if fail { throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "注册被拒绝"]) }
            status = enabled ? .enabled : .notRegistered
        })
        let settings = SettingsStore(defaults: defaults, login: client)
        settings.setLaunchAtLogin(true)
        XCTAssertFalse(settings.launchAtLogin)
        XCTAssertTrue(settings.loginError?.contains("注册被拒绝") == true)
        fail = false
        settings.setLaunchAtLogin(true)
        XCTAssertTrue(settings.launchAtLogin)
        XCTAssertNil(settings.loginError)
        status = .requiresApproval
        settings.refreshLoginStatus()
        XCTAssertFalse(settings.launchAtLogin)
        XCTAssertEqual(settings.loginStatus, .requiresApproval)
        status = .notRegistered
        settings.refreshLoginStatus()
        XCTAssertFalse(settings.launchAtLogin)
        settings.menuBarDisplay = .cpu
        settings.refreshInterval = .twoSeconds
        let reopened = SettingsStore(defaults: defaults, login: client)
        XCTAssertEqual(reopened.menuBarDisplay, .cpu)
        XCTAssertEqual(reopened.refreshInterval, .twoSeconds)
        XCTAssertFalse(reopened.launchAtLogin)
        XCTAssertEqual(attempts, 2)
        XCTAssertNil(defaults.object(forKey: "watchtower.launchAtLogin"))
    }
}
