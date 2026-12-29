import SwiftUI
import XCTest
@testable import WatchTower

final class ProcessComparisonTests: XCTestCase {
    private let mb: UInt64 = 1_048_576
    private let target = ProcessListEntry.ID(pid: 8231, started: 123)
    private func row(pid: pid_t = 8231, started: UInt64? = 123, cpu: Double? = nil) -> ProcessListEntry {
        .init(pid: pid, started: started, name: "Helper", application: "Browser",
              memoryBytes: 320 * mb, cpuPercent: cpu)
    }

    func testCompareReadingsOutsideTopTenWithoutRequestingAllProcesses() throws {
        let sampler = ProcessSampler()
        let demand = SamplingDemand(cpuRows: 10, memoryRows: 10, comparisonPIDs: [8231, 4, 8])
        let second = UInt64((1 / ProcessSampler.secondsPerTick).rounded())
        func tick(_ ticks: UInt64) -> ProcessSampler.Ranking {
            sampler.sample(pids: [8231, 4] + (10...25).map { pid_t($0) }, demand: demand, elapsed: 2) { pid in
                if pid == 4 { return nil }
                let value: UInt64 = pid == 8231 ? 1 : 2
                return .init(started: 123, cpuTicks: value * ticks, memoryBytes: value * 320 * self.mb,
                             id: String(pid), name: "Same")
            }
        }
        _ = tick(0)
        let next = tick(second)
        XCTAssertNil(next.all)
        XCTAssertNil(next.recorded)
        XCTAssertEqual(next.cpu.count, 10)
        XCTAssertEqual(next.memory.count, 10)
        XCTAssertFalse((next.memory + next.cpu).contains { $0.id == "8231" })
        let comparisons = try XCTUnwrap(next.comparisons)
        XCTAssertEqual(comparisons.rows.count, 2)
        let match = comparisons.match(target)
        let memory = ProcessComparisonText(tab: .memory, recorded: Double(860 * mb), match: match)
        XCTAssertEqual(memory.historical, "860 MB")
        XCTAssertEqual(memory.current, "320 MB")
        XCTAssertEqual(memory.difference, "少 540 MB")
        XCTAssertTrue(memory.canLocate)
        let cpu = ProcessComparisonText(tab: .cpu, recorded: 18.5, match: match)
        XCTAssertEqual(cpu.current, "50.0%")
        XCTAssertEqual(cpu.difference, "多 31.5 个百分点")
        XCTAssertEqual(comparisons.match(.init(pid: 4, started: 2)).status, "无法确认")
        XCTAssertEqual(comparisons.match(.init(pid: 8, started: 2)).status, "当前未找到")
        XCTAssertEqual(comparisons.match(.init(pid: 9, started: 2)).status, "采集中")
        XCTAssertEqual(comparisons.match(.init(pid: 8231, started: 98)).status, "原进程已结束")
    }

    func testUnknownMissingReusedAndCollectingNeverShowFalseLiveValues() {
        for (entry, message) in [(row(started: nil) as ProcessListEntry?, "无法确认"),
                                 (row(started: 0), "无法确认"), (row(started: 111), "原进程已结束"),
                                 (nil, "当前未找到")] {
            let result = ProcessComparisonText(tab: .cpu, recorded: 90, match: .resolve(target, row: entry))
            XCTAssertEqual(result.difference, message)
            XCTAssertFalse(result.canLocate)
            XCTAssertEqual(result.current, "—")
        }
        let unavailable = ProcessComparisons(requested: [target.pid], rows: [:], available: false)
        XCTAssertEqual(unavailable.match(target).status, "无法确认")
        let collecting = ProcessComparisonText(tab: .cpu, recorded: 101, match: .found(row()))
        XCTAssertEqual(collecting.difference, "采集中")
        XCTAssertEqual(collecting.current, "—")
        let zero = ProcessComparisonText(tab: .cpu, recorded: 101, match: .found(row(cpu: 0)))
        XCTAssertEqual(zero.current, "0.0%")
        XCTAssertEqual(zero.difference, "少 101.0 个百分点")
    }

    @MainActor
    func testNewScanRequiredForNavigationAndNameSearchNeverSelectsAnInstance() {
        let list = ProcessListState()
        var sample = MetricsSnapshot()
        sample.sequence = 7
        sample.allProcesses = [row(), row(pid: 82310)]
        list.query = "old"
        list.locate(target, after: 7, byCPU: true)
        XCTAssertTrue(list.query.isEmpty)
        XCTAssertNil(list.resolve(in: sample))
        XCTAssertNil(list.selection)
        sample.sequence += 1
        sample.allProcesses = nil
        XCTAssertNil(list.resolve(in: sample))
        sample.sequence += 1
        sample.allProcesses = [row(pid: 82310), row()]
        XCTAssertEqual(list.resolve(in: sample), target)
        XCTAssertEqual(list.selection, target)
        XCTAssertNil(list.status)
        for (entry, message) in [(row(started: 456), "原进程已结束"),
                                 (row(pid: 2233), "当前未找到"), (row(started: nil), "无法确认")] {
            list.locate(target, after: sample.sequence, byCPU: false)
            sample.sequence += 1
            sample.allProcesses = [entry]
            XCTAssertNil(list.resolve(in: sample))
            XCTAssertNil(list.selection)
            XCTAssertEqual(list.status, message)
            sample.sequence += 1
            sample.allProcesses = [row()]
            XCTAssertNil(list.resolve(in: sample))
            XCTAssertNil(list.selection)
        }
        list.locate(target, after: sample.sequence, byCPU: false)
        list.search(name: "Browser", byCPU: false)
        XCTAssertEqual(list.rows(in: [row(), row(started: 456)]).count, 2)
        XCTAssertNil(list.selection)
        XCTAssertNil(list.status)
        XCTAssertNil(list.target)
    }

    @MainActor
    func testConfirmedSelectionScrollsIntoViewInAnOffscreenTable() async throws {
        _ = NSApplication.shared
        let store = MetricsStore(), list = ProcessListState()
        let name = "app.watchtower.tests.navigation.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let settings = SettingsStore(defaults: defaults, login: .init(status: { .notRegistered }, setEnabled: { _ in }))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 420),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.contentView = nil
            window.close()
            store.shutdown()
            defaults.removePersistentDomain(forName: name)
        }
        let entries = (1...300).map { row(pid: pid_t($0)) }
        var frame = MetricsSnapshot()
        frame.sequence = 10
        frame.allProcesses = entries
        store.apply(frame)
        let host = NSHostingView(rootView: ProcessListView().environmentObject(store)
            .environmentObject(settings).environmentObject(list))
        window.contentView = host

        func table(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            for child in view.subviews {
                if let table = table(in: child) { return table }
            }
            return nil
        }
        func waitForTable(_ ready: (NSTableView) -> Bool) async throws {
            for _ in 0..<60 {
                host.layoutSubtreeIfNeeded()
                if let table = table(in: host), ready(table) { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTFail("The offscreen table did not reach the expected selection and visible range")
        }

        let index = 270
        try await waitForTable { $0.numberOfRows == entries.count && !NSLocationInRange(index, $0.rows(in: $0.visibleRect)) }
        list.locate(entries[index].id, after: frame.sequence, byCPU: false)
        XCTAssertNil(list.selection)
        frame.sequence += 1
        store.apply(frame)
        try await waitForTable { $0.selectedRow == index && NSLocationInRange(index, $0.rows(in: $0.visibleRect)) }
        XCTAssertEqual(list.selection, entries[index].id)
    }
}
