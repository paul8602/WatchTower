import XCTest
@testable import WatchTower

final class HistoryTests: XCTestCase {
    private func time(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    private func frame(_ seconds: TimeInterval, _ value: Double?, reset: Bool = false) -> MetricsSnapshot {
        var sample = MetricsSnapshot(timestamp: time(seconds), startsNewSeries: reset)
        sample.cpu.totalPercent = value
        sample.memory.usedPercent = value
        sample.gpu.utilizationPercent = value
        sample.network.downloadBytesPerSecond = value
        sample.network.uploadBytesPerSecond = value
        sample.disk.readBytesPerSecond = value
        sample.disk.writeBytesPerSecond = value
        return sample
    }

    func testHourFollowsTimeAcrossChangesAndGPUExpiresWithoutNewReadings() {
        let storage = HistoryStore()
        var t = 0
        let intervals = [1, 2, 4]
        var index = 0
        while t <= 7500 {
            var sample = frame(Double(t), 24)
            if t > 3500 { sample.gpu.utilizationPercent = nil }
            storage.record(sample)
            if t >= 3600 && index.isMultiple(of: 73) {
                for metric in MetricTab.allCases where metric != .gpu {
                    let series = storage.timeline(for: metric)
                    XCTAssertEqual(series.points.first?.date, time(Double(t - 3600)))
                    XCTAssertNil(series.reading(at: time(Double(t - 3600) - 0.1)))
                    XCTAssertEqual(series.points.last?.date, time(Double(t)))
                    XCTAssertEqual(series.points.first(where: { !$0.isSummary })?.date, time(Double(t - 900)))
                    XCTAssertEqual(series.points.reduce(0) { $0 + $1.end.timeIntervalSince($1.date) }, 3600, accuracy: 0.001)
                    XCTAssertTrue(zip(series.points, series.points.dropFirst()).allSatisfy { $0.end == $1.date })
                }
            }
            t += intervals[index % 3]
            index += 1
        }
        XCTAssertTrue(storage.timeline(for: .gpu).points.isEmpty)
        XCTAssertEqual(storage.timeline(for: .disk).points.first?.value, 48)
        XCTAssertEqual(storage.timeline(for: .network).points.last?.value, 48)
    }

    func testWeightedMinutePeakAndPartialExpiration() {
        let history = HistoryStore()
        history.record(frame(0, 90))
        history.record(frame(10, 30))
        history.record(frame(60, nil))
        history.record(frame(960, nil))
        let minute = history.timeline(for: .cpu).points.first
        XCTAssertEqual(minute?.value, 40)
        XCTAssertEqual(minute?.peak, 90)
        XCTAssertEqual(minute?.date, time(0))
        XCTAssertEqual(minute?.end, time(60))
        history.record(frame(3605, nil))
        let partial = history.timeline(for: .cpu).points.first
        XCTAssertEqual(partial?.date, time(5))
        XCTAssertEqual(partial?.value ?? 0, 1950.0 / 55.0, accuracy: 0.001)
        history.record(frame(3610, nil))
        XCTAssertEqual(history.timeline(for: .cpu).points.first?.peak, 30)
        history.record(frame(3660, nil))
        XCTAssertTrue(history.timeline(for: .cpu).points.isEmpty)
    }

    func testMinuteBoundarySplitAndGapsInsideOneMinute() {
        let history = HistoryStore()
        for (t,value) in [(0, 0.0), (10, nil), (40, 60), (65, 10), (70, nil), (1000, nil)] as [(Double,Double?)] {
            history.record(frame(t, value))
        }
        let series = history.timeline(for: .memory)
        XCTAssertEqual(series.points.count, 3)
        XCTAssertNil(series.reading(at: time(10)))
        XCTAssertNil(series.reading(at: time(25)))
        XCTAssertEqual(series.reading(at: time(5))?.value, 40)
        XCTAssertEqual(series.reading(at: time(45))?.peak, 60)
        XCTAssertEqual(series.reading(at: time(60))?.value, 35)
        XCTAssertNotEqual(series.points.first?.segment, series.points.last?.segment)
        XCTAssertNil(series.reading(at: time(70)))
    }

    func testPinnedReadingGapAndSleepPastRetention() {
        let history = HistoryStore()
        history.record(frame(0, 0))
        history.record(frame(5, 70))
        history.record(frame(10, 20))
        let selected = HistorySelection(time: time(6), in: history.timeline(for: .cpu))
        history.record(frame(55, 20, reset: true))
        history.record(frame(56, 40))
        let series = history.timeline(for: .cpu)
        XCTAssertEqual(series.reading(at: time(1))?.value, 0)
        XCTAssertNil(HistorySelection(time: time(50), in: series).point)
        XCTAssertEqual(series.reading(at: series.now)?.value, 40)
        XCTAssertNotEqual(series.reading(at: time(55))?.segment, selected.point?.segment)
        history.record(frame(1000, 60))
        XCTAssertEqual(selected.point?.value, 70)
        XCTAssertFalse(selected.point!.isSummary)
        XCTAssertTrue(history.timeline(for: .cpu).reading(at: time(6))!.isSummary)
        history.record(frame(4900, nil, reset: true))
        for tab in MetricTab.allCases { XCTAssertTrue(history.timeline(for: tab).points.isEmpty) }
    }

    func testClockRollbackAndDuplicateTimestamp() {
        let history = HistoryStore()
        history.record(frame(100, 5))
        history.record(frame(100, 30))
        XCTAssertEqual(history.timeline(for: .memory).points.map(\.value), [30])
        history.record(frame(95, 14))
        XCTAssertEqual(history.timeline(for: .cpu).points.map(\.value), [14])
    }

    func testPartialRatesAndInvalidValuesAreGapsWhileZeroIsRecorded() {
        let history = HistoryStore()
        history.record(frame(0, 0))
        var bad = frame(2, 30)
        bad.network.uploadBytesPerSecond = nil
        bad.disk.readBytesPerSecond = nil
        bad.gpu.utilizationPercent = .nan
        bad.cpu.totalPercent = .infinity
        bad.memory.usedPercent = -1
        history.record(bad)
        history.record(frame(4, 0))
        for tab in MetricTab.allCases {
            let timeline = history.timeline(for: tab)
            XCTAssertEqual(timeline.reading(at: time(1))?.value, 0)
            XCTAssertNil(timeline.reading(at: time(2)))
            XCTAssertNil(timeline.reading(at: time(3)))
            XCTAssertEqual(timeline.reading(at: time(4))?.value, 0)
            XCTAssertNotEqual(timeline.points.first?.segment, timeline.points.last?.segment)
        }
    }

    func testLateAndUnavailableMetricsKeepTheSameTimeAxisAfterSleep() {
        let history = HistoryStore()
        history.record(frame(0, nil))
        var late = frame(1200, 33)
        late.gpu.utilizationPercent = nil
        history.record(late)
        for tab in MetricTab.allCases {
            let timeline = history.timeline(for: tab)
            XCTAssertEqual(timeline.windowStart(span: 3600), time(0))
            XCTAssertEqual(timeline.windowStart(span: 900), time(300))
            XCTAssertNil(timeline.reading(at: time(800)))
        }
        history.record(frame(5100, 17, reset: true))
        for tab in MetricTab.allCases {
            let timeline = history.timeline(for: tab)
            XCTAssertEqual(timeline.windowStart(span: 3600), time(1500))
            XCTAssertEqual(timeline.points.map(\.date), [time(5100)])
            XCTAssertNil(timeline.reading(at: time(5099)))
        }
    }

    @MainActor
    func testWindowClosureKeepsHistoryShutdownClearsAllMetrics() {
        let store = MetricsStore()
        let id = UUID()
        store.updateConsumer(id: id, tab: .memory, compact: false)
        store.apply(frame(1, 10))
        store.updateConsumer(id: id, tab: nil, compact: false)
        store.apply(frame(3, 80))
        for tab in MetricTab.allCases { XCTAssertEqual(store.history.timeline(for: tab).points.count, 2) }
        store.shutdown()
        XCTAssertNil(store.history.lastDate)
        XCTAssertNil(store.snapshot.cpu.totalPercent)
        let restarted = MetricsStore()
        for tab in MetricTab.allCases {
            XCTAssertTrue(store.history.timeline(for: tab).points.isEmpty)
            XCTAssertTrue(restarted.history.timeline(for: tab).points.isEmpty)
        }
    }
}
