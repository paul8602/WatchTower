import XCTest
@testable import WatchTower

final class RateTests: XCTestCase {
    private let wifi = NetworkSampler.Interface(name: "en0", index: 1)
    private let cable = NetworkSampler.Interface(name: "en1", index: 2)

    func testInterfaceJoinRemovalAndReplacement() {
        let network = NetworkSampler()
        let a = Counters(input: 100, output: 200)
        let b = Counters(input: 1_000_000, output: 900_000)
        XCTAssertEqual(network.sample([wifi: a], elapsed: nil).state, .collecting)
        let joined = network.sample([wifi: Counters(input: 2148, output: 224), cable: b], elapsed: 2)
        XCTAssertEqual(joined.downloadBytesPerSecond, 1024)
        XCTAssertEqual(joined.uploadBytesPerSecond, 12)
        XCTAssertEqual(joined.downloadTotal, 1_002_148)
        XCTAssertNil(joined.interfaces.first { $0.name == "en1" }?.downloadBytesPerSecond)
        let removed = network.sample([cable: b], elapsed: 1)
        XCTAssertEqual(removed.downloadBytesPerSecond, 0)
        XCTAssertEqual(removed.uploadBytesPerSecond, 0)
        let replaced = NetworkSampler.Interface(name: "en1", index: 3)
        XCTAssertNil(network.sample([replaced: b], elapsed: 2).downloadBytesPerSecond)
    }

    func testNetworkRegressionFailureAndIdle() {
        let sampler = NetworkSampler()
        let a = Counters(input: 5000, output: 300)
        let reset = Counters(input: 120, output: 400)
        _ = sampler.sample([wifi: a], elapsed: nil)
        XCTAssertNil(sampler.sample([wifi: reset], elapsed: 2).downloadBytesPerSecond)
        XCTAssertEqual(sampler.sample([wifi: reset], elapsed: 2).downloadBytesPerSecond, 0)
        let failure = sampler.sample([:], elapsed: 1)
        XCTAssertEqual(failure.state, .unavailable)
        XCTAssertNil(failure.downloadTotal)
        XCTAssertNil(failure.uploadBytesPerSecond)
        XCTAssertEqual(sampler.sample([wifi: a], elapsed: 1).state, .collecting)
        XCTAssertNil(sampler.sample([wifi: a], elapsed: nil).downloadBytesPerSecond)
    }

    func testDiskHotPlugAndCounterRollback() {
        let disk = DiskSampler()
        let initial = Counters(input: 100, output: 400)
        let external = Counters(input: 1_000_000, output: 9_000_000)
        let first = disk.sample([10: initial, 20: external], elapsed: nil)
        XCTAssertNil(first.readBytesPerSecond)
        let removed = disk.sample([10: Counters(input: 200, output: 420)], elapsed: 2)
        XCTAssertEqual(removed.readBytesPerSecond, 50)
        XCTAssertEqual(removed.writeBytesPerSecond, 10)
        let joined = disk.sample([10: Counters(input: 400, output: 520), 30: external], elapsed: 1)
        XCTAssertEqual(joined.readBytesPerSecond, 200)
        XCTAssertEqual(joined.writeBytesPerSecond, 100)
        let reset = disk.sample([10: initial, 30: Counters(input: 1_000_004, output: 9_000_010)], elapsed: 2)
        XCTAssertEqual(reset.readBytesPerSecond, 2)
        XCTAssertEqual(reset.writeBytesPerSecond, 5)
    }

    func testDiskFailureAndWakeRebuildBaseline() {
        let disk = DiskSampler()
        let counts: [UInt64: Counters] = [4: Counters(input: 8000, output: 2000)]
        _ = disk.sample(counts, elapsed: nil)
        let missing = disk.sample([:], elapsed: 2)
        XCTAssertNil(missing.writeBytesPerSecond)
        XCTAssertEqual(missing.state, .unavailable)
        XCTAssertEqual(disk.sample(counts, elapsed: 1).state, .collecting)
        XCTAssertEqual(disk.sample(counts, elapsed: 1).readBytesPerSecond, 0)
        XCTAssertNil(disk.sample(counts, elapsed: nil).readBytesPerSecond)
        XCTAssertNil(disk.sample(counts, elapsed: 0).writeBytesPerSecond)
        XCTAssertNil(disk.sample([4: Counters(input: 0, output: 0)], elapsed: 1).readBytesPerSecond)
    }
}
