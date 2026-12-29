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
    func testOnlyVisibleDetailRequestsComparisonAndHidingKeepsRecording() async {
        _ = NSApplication.shared
        let source = ProcessSampler(listPIDs: { [getpid()] }, resolve: { _ in ("self", "Self", nil) })
        let store = MetricsStore(sampler: MetricsSampler(processSampler: source))
        let window = TestMetricWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = MetricWindowObserver.ObserverView()
        window.contentView = view
        defer { window.contentView = nil; store.shutdown() }
        view.configure(store: store, consumer: .compare([getpid()]))
        store.start(interval: 60)
        store.startRecording(.fifteen)
        let session = store.recording?.id
        func verify(_ visible: Bool) async {
            let sampled = expectation(description: "next comparison demand")
            let token = store.$snapshot.dropFirst().prefix(1).sink { _ in sampled.fulfill() }
            store.didWake()
            await fulfillment(of: [sampled], timeout: 4)
            token.cancel()
            XCTAssertEqual(store.snapshot.comparisons?.rows[getpid()]?.pid, visible ? getpid() : nil)
            XCTAssertNil(store.snapshot.allProcesses)
            XCTAssertEqual(store.processHistory.latest?.session, session)
            XCTAssertEqual(store.processHistory.latest?.time, store.snapshot.timestamp)
        }
        await verify(true)
        window.setMinimized(true)
        await verify(false)
        window.setMinimized(false)
        await verify(true)
        view.disconnect()
        await verify(false)
    }

    @MainActor
    func testFullProcessListOnlyWhileItsWindowIsVisible() async {
        _ = NSApplication.shared
        let sampler = ProcessSampler(listPIDs: { [getpid()] }, resolve: { _ in ("self", "Self", nil) })
        let store = MetricsStore(sampler: MetricsSampler(processSampler: sampler))
        let window = TestMetricWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = MetricWindowObserver.ObserverView()
        window.contentView = view
        defer { window.contentView = nil; store.shutdown() }
        store.updateConsumer(id: UUID(), tab: .memory, compact: true)
        view.configure(store: store, consumer: .processList)
        store.start(interval: 60)
        func verify(_ visible: Bool) async {
            let sampled = expectation(description: "current process list demand")
            let token = store.$snapshot.dropFirst().sink { _ in sampled.fulfill() }
            store.didWake()
            await fulfillment(of: [sampled], timeout: 3)
            token.cancel()
            XCTAssertEqual(store.snapshot.allProcesses?.first?.pid, visible ? getpid() : nil)
            XCTAssertEqual(store.snapshot.memory.topProcesses.count, 1)
        }
        await verify(true)
        window.setMinimized(true)
        await verify(false)
        window.setMinimized(false)
        await verify(true)
        window.covered = true
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        await verify(false)
        window.covered = false
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        await verify(true)
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window)
        await verify(false)
    }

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
            view.configure(store: store, consumer: .page(tab, compact: false))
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
