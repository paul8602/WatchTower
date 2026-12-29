import AppKit
import Combine
import XCTest
@testable import WatchTower

final class ProcessHistoryTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func rankings(_ value: Double = 50) -> RecordedRankings {
        let row = RecordedRankings.Process(id: .init(pid: 8231, started: 13), name: "Renderer", value: value)
        return RecordedRankings(cpu: [.init(name: "Browser", value: value, children: [row])], memory: [])
    }

    func testBothRankingsUseAllChildrenButOnlyRetainThreePerMetric() throws {
        let sampler = ProcessSampler(loadIcon: { _ in XCTFail("hidden recording requested icons"); return NSImage() })
        let pids: [pid_t] = [10, 9, 8, 7, 6, 5, 4, 3, 2, 2, 1]
        let cpuSecond = UInt64((1 / ProcessSampler.secondsPerTick).rounded())
        func tick(_ second: UInt64) -> ProcessSampler.Ranking {
            sampler.sample(pids: pids, demand: SamplingDemand(recording: true), elapsed: 1) { pid in
                let helper = pid <= 4
                return .init(started: UInt64(pid) + 100, cpuTicks: second * cpuSecond * (helper ? UInt64(pid) : 1),
                             memoryBytes: helper ? UInt64(5 - pid) * 10 : 1,
                             id: helper ? "/secret/App" : "/secret/\(pid)", name: "/secret/Same",
                             path: "/secret/exe", processName: "/secret/Helper")
            }
        }
        let first = tick(0)
        XCTAssertNil(first.all)
        XCTAssertTrue(first.cpu.isEmpty && first.memory.isEmpty)
        XCTAssertEqual(first.cpuState, .collecting)
        XCTAssertTrue(try XCTUnwrap(first.recorded).cpu.isEmpty)
        let second = try XCTUnwrap(tick(1).recorded)
        for list in [second.cpu, second.memory] {
            XCTAssertEqual(list.count, 5)
            XCTAssertEqual(list.first?.children.count, 3)
            XCTAssertEqual(list.first?.name, "Same")
            XCTAssertTrue(list.flatMap(\.children).allSatisfy { $0.name == "Helper" && $0.id.started != nil })
            XCTAssertEqual(list.dropFirst().compactMap { $0.children.first?.id.pid }, [10, 5, 6, 7])
        }
        XCTAssertEqual(second.memory[0].value, 100)
        XCTAssertEqual(second.memory[0].children.map(\.value), [40, 30, 20])
        XCTAssertEqual(second.memory[0].children.map(\.id.pid), [1, 2, 3])
        XCTAssertEqual(second.cpu[0].value, 1000, accuracy: 0.001)
        XCTAssertEqual(second.cpu[0].children.map(\.id.pid), [4, 3, 2])
        XCTAssertFalse(String(reflecting: second).contains("secret"))
        XCTAssertEqual(sampler.cachedIcons, 0)
    }

    func testNestedHelperBundleUsesOuterApplication() {
        let app = "/Applications/Browser.app"
        XCTAssertEqual(ProcessSampler.enclosingAppPath(app + "/Contents/Helpers/Renderer.app/Contents/MacOS/Renderer"), app)
        XCTAssertEqual(ProcessSampler.enclosingAppPath(app + "/Contents/MacOS/Browser"), app)
        XCTAssertNil(ProcessSampler.enclosingAppPath("/usr/local/bin/task"))
    }

    func testUnknownCPUNeverTurnsIntoZeroAndTiesAreStable() throws {
        let sampler = ProcessSampler()
        func tick(_ started: UInt64) throws -> RecordedRankings {
            try XCTUnwrap(sampler.sample(pids: [8, 7, 6], demand: SamplingDemand(recording: true), elapsed: 2) { pid in
                .init(started: pid == 7 ? started : 1, cpuTicks: 5, memoryBytes: 10, id: "one", name: "App")
            }.recorded)
        }
        XCTAssertTrue(try tick(1).cpu.isEmpty)
        let next = try tick(2)
        XCTAssertEqual(next.cpu.first?.children.map(\.id.pid), [6, 8])
        XCTAssertEqual(next.cpu.first?.value, 0)
        XCTAssertEqual(next.memory.first?.children.map(\.id.pid), [6, 7, 8])
        sampler.reset()
        XCTAssertTrue(try tick(2).cpu.isEmpty)
    }

    func testFrameCoverageEndsAtPausesMissedTicksAndWake() throws {
        let history = ProcessHistory(), one = UUID(), two = UUID()
        func add(_ second: Double, _ id: UUID?, wake: Bool = false) {
            history.record(at: start.addingTimeInterval(second), session: id, rankings: rankings(second),
                           cadence: 2, discontinuity: wake)
        }
        add(0, one)
        add(2, one)
        add(4, nil)
        add(6, two)
        add(8, two, wake: true)
        add(12, two)
        add(14, two)
        for t in [3.0, 4, 5, 7, 9, 11, 15] { XCTAssertNil(history.frame(at: start.addingTimeInterval(t))) }
        XCTAssertEqual(history.frame(at: start.addingTimeInterval(1))?.time, start)
        XCTAssertEqual(history.frame(at: start.addingTimeInterval(2))?.session, one)
        XCTAssertEqual(history.frame(at: start.addingTimeInterval(13))?.session, two)
        XCTAssertEqual(history.spans.count, 4)
        XCTAssertEqual(history.adjacent(to: start.addingTimeInterval(7), forward: true), start.addingTimeInterval(8))
        XCTAssertEqual(history.adjacent(to: start.addingTimeInterval(7), forward: false), start.addingTimeInterval(6))
        add(3599, nil)
        XCTAssertNotNil(history.frame(at: start))
        add(3600, nil)
        XCTAssertNil(history.frame(at: start))
        XCTAssertNil(history.frame(at: start.addingTimeInterval(1)))
        XCTAssertEqual(history.spans.first?.lowerBound, start.addingTimeInterval(2))
        add(3614, nil)
        XCTAssertTrue(history.spans.isEmpty)
        XCTAssertEqual(history.count, 0)
        add(3700, two)
        add(3200, one)
        XCTAssertEqual(history.count, 1)
        XCTAssertNil(history.frame(at: start.addingTimeInterval(3700)))
    }

    func testRepeatedHoursAndExtraRequestsRemainBounded() {
        let history = ProcessHistory()
        let values = rankings()
        for iteration in 0..<3 {
            let session = UUID()
            for tick in 0..<7200 {
                let time = start.addingTimeInterval(Double(iteration * 3600) + Double(tick) / 2)
                history.record(at: time, session: session, rankings: values, cadence: 1, discontinuity: false)
            }
            XCTAssertEqual(history.count, ProcessHistory.capacity)
            XCTAssertEqual(history.spans.count, 1)
            XCTAssertEqual(history.latest?.session, session)
        }
        history.record(at: start.addingTimeInterval(14400), session: nil, rankings: nil,
                       cadence: 4, discontinuity: false)
        XCTAssertEqual(history.count, 0)
        XCTAssertTrue(history.spans.isEmpty)
    }

    @MainActor
    func testSixSecondPeakAtTenAndFortyMinutesPreservesExactFrameWithoutIncident() throws {
        let store = MetricsStore()
        XCTAssertNil(store.recording)
        store.startRecording(.fifteen)
        for t in 0...2404 {
            var frame = MetricsSnapshot(timestamp: start.addingTimeInterval(Double(t)))
            frame.cpu.totalPercent = (2..<8).contains(t) ? 95 : 15
            if t < 10 { frame.recorded = rankings(Double(t)) }
            if t == 10 { store.stopRecording() }
            store.apply(frame)
            XCTAssertNil(store.snapshot.recorded)
            if t == 604 || t == 2404 {
                let time = start.addingTimeInterval(4.5)
                let selected = HistorySelection(time: time, in: store.history.timeline(for: .cpu))
                XCTAssertEqual(selected.point?.isSummary, t > 900)
                if t > 900 {
                    XCTAssertEqual(selected.point?.peak, 95)
                    XCTAssertLessThan(try XCTUnwrap(selected.point?.value), 95)
                } else { XCTAssertEqual(selected.point?.value, 95) }
                let actual = try XCTUnwrap(store.processHistory.frame(at: time))
                XCTAssertEqual(actual.time, start.addingTimeInterval(4))
                XCTAssertEqual(actual.rankings.cpu.first?.children.first?.value, 4)
                XCTAssertNil(store.processHistory.frame(at: start.addingTimeInterval(10)))
                XCTAssertTrue(store.incidents.events.isEmpty)
            }
        }
        store.shutdown()
        XCTAssertTrue(store.processHistory.spans.isEmpty)
        XCTAssertNil(store.history.lastDate)
        XCTAssertNil(MetricsStore().recording)
    }
}
