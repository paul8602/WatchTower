import AppKit
import Combine
import XCTest
@testable import WatchTower

/// Use real AppKit observation without ordering windows into the user's workspace.
private final class TestMetricWindow: NSWindow {
    var minimized = false
    var covered = false
    override var isMiniaturized: Bool { minimized }
    override var isVisible: Bool { true }
    override var occlusionState: NSWindow.OcclusionState { covered ? [] : .visible }

    func setMinimized(_ value: Bool) {
        minimized = value
        let name = value ? NSWindow.didMiniaturizeNotification : NSWindow.didDeminiaturizeNotification
        NotificationCenter.default.post(name: name, object: self)
    }
}

final class WindowObserverTests: XCTestCase {
    @MainActor
    func testMiniaturizeRestoreCoverAndClose() async {
        _ = NSApplication.shared
        let processes = ProcessSampler(listPIDs: { [getpid()] }, resolve: { _ in ("self", "Self", nil) })
        let disk = DiskSampler { [DiskVolumeMetric(name: "A", path: "/", totalBytes: 5000, freeBytes: 3000)] }
        let store = MetricsStore(sampler: MetricsSampler(processSampler: processes, diskSampler: disk))
        func window(_ tab: MetricTab) -> TestMetricWindow {
            let view = MetricWindowObserver.ObserverView()
            let host = TestMetricWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
            host.isReleasedWhenClosed = false
            host.contentView = view
            view.configure(store: store, tab: tab, compact: false)
            return host
        }
        let one = window(.memory)
        let two = window(.disk)
        defer { one.contentView = nil; two.contentView = nil }
        func verify(processes: Bool, volumes: Bool) async {
            let fresh = expectation(description: "snapshot for current windows")
            let token = store.$snapshot.dropFirst().sink { _ in fresh.fulfill() }
            store.didWake()
            await fulfillment(of: [fresh], timeout: 3)
            token.cancel()
            XCTAssertEqual(!store.snapshot.memory.topProcesses.isEmpty, processes)
            XCTAssertEqual(!store.snapshot.disk.volumes.isEmpty, volumes)
        }
        store.start(interval: 60)
        await verify(processes: true, volumes: true)
        one.setMinimized(true)
        one.setMinimized(true)
        await verify(processes: false, volumes: true)
        two.setMinimized(true)
        await verify(processes: false, volumes: false)
        one.setMinimized(false)
        await verify(processes: true, volumes: false)
        one.covered = true
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: one)
        await verify(processes: false, volumes: false)
        two.setMinimized(false)
        await verify(processes: false, volumes: true)
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: two)
        await verify(processes: false, volumes: false)
    }
}
