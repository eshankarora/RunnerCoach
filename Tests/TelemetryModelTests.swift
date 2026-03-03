import XCTest
@testable import RunnerCoach

@MainActor
final class TelemetryModelTests: XCTestCase {

    var model: TelemetryModel!

    override func setUp() async throws {
        model = TelemetryModel()
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: HR Trend
    // ─────────────────────────────────────────────────────────────────────────

    func test_hrTrend_rising_returnsUp() {
        for hr in stride(from: 140.0, through: 170.0, by: 2.0) {
            model.updateHeartRate(hr)
        }
        XCTAssertEqual(model.snapshot().hrTrend, .up)
    }

    func test_hrTrend_falling_returnsDown() {
        for hr in stride(from: 170.0, through: 140.0, by: -2.0) {
            model.updateHeartRate(hr)
        }
        XCTAssertEqual(model.snapshot().hrTrend, .down)
    }

    func test_hrTrend_flat_returnsStable() {
        for _ in 0..<20 { model.updateHeartRate(155.0) }
        XCTAssertEqual(model.snapshot().hrTrend, .stable)
    }

    func test_hrTrend_insufficientData_returnsStable() {
        model.updateHeartRate(160)           // only 1 sample
        XCTAssertEqual(model.snapshot().hrTrend, .stable)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Ring Buffer
    // ─────────────────────────────────────────────────────────────────────────

    func test_ringBuffer_capsAtCapacity() {
        var buf = RingBuffer<Int>(capacity: 5)
        for i in 0..<10 { buf.append(i) }
        XCTAssertEqual(buf.elements.count, 5)
        XCTAssertEqual(buf.elements.last, 9,  "Last element should be most-recently appended")
        XCTAssertEqual(buf.elements.first, 5, "First element should be oldest still in buffer")
    }

    func test_ringBuffer_belowCapacity_preservesOrder() {
        var buf = RingBuffer<Int>(capacity: 10)
        buf.append(1); buf.append(2); buf.append(3)
        XCTAssertEqual(buf.elements, [1, 2, 3])
    }

    func test_ringBuffer_reset_clearsAll() {
        var buf = RingBuffer<Int>(capacity: 5)
        for i in 0..<5 { buf.append(i) }
        buf.reset()
        XCTAssertEqual(buf.count, 0)
        XCTAssertTrue(buf.elements.isEmpty)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Distance & Pace
    // ─────────────────────────────────────────────────────────────────────────

    func test_addDistance_onlyAccumulatesWhenSessionActive() {
        // Session not started → distance should stay 0
        model.addDistance(1.0)
        XCTAssertEqual(model.totalDistanceKm, 0.0)

        model.startSession()
        model.addDistance(1.0)
        XCTAssertEqual(model.totalDistanceKm, 1.0, accuracy: 0.001)
    }

    func test_startSession_resetsTotalDistance() {
        model.startSession()
        model.addDistance(3.5)
        model.endSession()

        model.startSession()
        XCTAssertEqual(model.totalDistanceKm, 0.0)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Recent Cues Cap
    // ─────────────────────────────────────────────────────────────────────────

    func test_recentCues_cappedAtMaxFive() {
        for i in 0..<10 { model.appendCue("cue \(i)") }
        XCTAssertEqual(model.recentCues.count, 5)
        XCTAssertEqual(model.recentCues.last, "cue 9")
        XCTAssertEqual(model.recentCues.first, "cue 5")
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Snapshot Goal
    // ─────────────────────────────────────────────────────────────────────────

    func test_snapshotReflectsGoal() {
        model.goal = .tempo
        XCTAssertEqual(model.snapshot().goal, .tempo)

        model.goal = .recovery
        XCTAssertEqual(model.snapshot().goal, .recovery)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: HR Drift Proxy
    // ─────────────────────────────────────────────────────────────────────────

    func test_hrDriftProxy_posWhenHRRisingAndPaceSlowing() {
        model.startSession()
        // Simulate 8 samples: HR rises, pace slows
        for i in 0..<4 { model.updateHeartRate(150 + Double(i) * 2) }  // 150..156
        for i in 0..<4 { model.addDistance(0.1) }                       // primes elapsed
        // Now simulate pace slowing by injecting directly
        for _ in 0..<4 { model.updatePaceFromLocation(5.0) }
        for i in 0..<4 { model.updateHeartRate(158 + Double(i) * 2) }  // 158..164
        for _ in 0..<4 { model.updatePaceFromLocation(5.5) }

        XCTAssertGreaterThan(model.hrDriftProxy, 0, "Drift proxy should be positive when HR rises and pace slows")
    }
}
