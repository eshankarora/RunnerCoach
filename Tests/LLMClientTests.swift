import XCTest
@testable import RunnerCoach

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Mock URLProtocol
// ─────────────────────────────────────────────────────────────────────────────

/// Intercepts all URLSession requests and returns a pre-configured response.
/// Inject via URLSessionConfiguration.protocolClasses = [MockURLProtocol.self]
final class MockURLProtocol: URLProtocol {

    static var mockStatusCode = 200
    static var mockJSON       = ""
    static var mockDelay: TimeInterval = 0   // seconds to wait before responding

    static func setResponse(statusCode: Int, json: String, delay: TimeInterval = 0) {
        mockStatusCode = statusCode
        mockJSON       = json
        mockDelay      = delay
    }

    static func reset() {
        mockStatusCode = 200
        mockJSON       = ""
        mockDelay      = 0
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let delay = MockURLProtocol.mockDelay
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            let response = HTTPURLResponse(
                url:            self.request.url!,
                statusCode:     MockURLProtocol.mockStatusCode,
                httpVersion:    nil,
                headerFields:   ["Content-Type": "application/json"]
            )!
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: MockURLProtocol.mockJSON.data(using: .utf8)!)
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - LLMClientTests
// ─────────────────────────────────────────────────────────────────────────────

final class LLMClientTests: XCTestCase {

    var client: LLMClient!

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
        let urlCfg = URLSessionConfiguration.ephemeral
        urlCfg.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: urlCfg)
        client = LLMClient(
            config: .init(
                apiKey:         "test-key",
                baseURL:        URL(string: "https://api.test.com/v1/messages")!,
                modelID:        "test-model",
                timeoutSeconds: 5,
                maxRetries:     0           // no retries in unit tests
            ),
            urlSession: session
        )
    }

    // ── Claude-style response ─────────────────────────────────────────────

    func test_claudeResponse_parsesCorrectly() async throws {
        MockURLProtocol.setResponse(statusCode: 200, json: claudeJSON("Stay steady, great pace!"))
        let cue = try await client.fetchCoachingCue(
            snapshot: fakeSnapshot(), recentCues: [], derivedOnly: true)
        XCTAssertEqual(cue, "Stay steady, great pace!")
    }

    // ── OpenAI-style response ─────────────────────────────────────────────

    func test_openAIResponse_parsesCorrectly() async throws {
        MockURLProtocol.setResponse(statusCode: 200, json: openAIJSON("Keep it up!"))
        let cue = try await client.fetchCoachingCue(
            snapshot: fakeSnapshot(), recentCues: [], derivedOnly: true)
        XCTAssertEqual(cue, "Keep it up!")
    }

    // ── HTTP error codes ─────────────────────────────────────────────────

    func test_http429_throwsHTTPError() async {
        MockURLProtocol.setResponse(statusCode: 429, json: "{\"error\":\"rate limited\"}")
        await assertThrows(LLMError.httpError(429)) {
            _ = try await self.client.fetchCoachingCue(
                snapshot: self.fakeSnapshot(), recentCues: [], derivedOnly: true)
        }
    }

    func test_http500_throwsHTTPError() async {
        MockURLProtocol.setResponse(statusCode: 500, json: "{\"error\":\"internal server error\"}")
        await assertThrows(LLMError.httpError(500)) {
            _ = try await self.client.fetchCoachingCue(
                snapshot: self.fakeSnapshot(), recentCues: [], derivedOnly: true)
        }
    }

    // ── Empty content ────────────────────────────────────────────────────

    func test_emptyContent_throwsNoContent() async {
        MockURLProtocol.setResponse(statusCode: 200, json: "{\"content\":[]}")
        await assertThrowsAny {
            _ = try await self.client.fetchCoachingCue(
                snapshot: self.fakeSnapshot(), recentCues: [], derivedOnly: true)
        }
    }

    // ── Redactor smoke test ──────────────────────────────────────────────

    func test_redactor_noTimestampsInPayload() {
        let snapshot = fakeSnapshot()
        let payload = Redactor.payload(from: snapshot, cues: ["ease up", "stay steady"])
        XCTAssertFalse(payload.contains("2025"), "Payload should not contain years/timestamps")
        XCTAssertTrue(payload.contains("current_hr="), "Payload should include HR")
        XCTAssertTrue(payload.contains("goal=endurance"), "Payload should include goal")
    }

    // ─────────────────────────────────────────────────────────────────────
    // MARK: Helpers
    // ─────────────────────────────────────────────────────────────────────

    func fakeSnapshot() -> TelemetrySnapshot {
        TelemetrySnapshot(
            heartRate:      155,
            pace:           5.2,
            cadence:        172,
            distanceKm:     3.5,
            elapsedSeconds: 1080,
            timestamp:      Date(),
            hrTrend:        .stable,
            paceTrend:      .stable,
            cadenceTrend:   .stable,
            hrDriftProxy:   2.0,
            goal:           .endurance
        )
    }

    func claudeJSON(_ text: String) -> String {
        """
        {"id":"msg_1","content":[{"type":"text","text":"\(text)"}],"model":"test","stop_reason":"end_turn"}
        """
    }

    func openAIJSON(_ text: String) -> String {
        """
        {"id":"cmpl_1","object":"chat.completion","choices":[{"message":{"role":"assistant","content":"\(text)"},"finish_reason":"stop","index":0}]}
        """
    }

    /// Asserts that the async block throws any error.
    func assertThrowsAny(block: () async throws -> Void) async {
        do {
            try await block()
            XCTFail("Expected an error to be thrown")
        } catch { /* pass */ }
    }

    /// Asserts that the async block throws a specific LLMError.
    func assertThrows(_ expected: LLMError, block: () async throws -> Void) async {
        do {
            try await block()
            XCTFail("Expected \(expected) to be thrown")
        } catch let error as LLMError {
            switch (error, expected) {
            case (.httpError(let a), .httpError(let b)):
                XCTAssertEqual(a, b)
            case (.noContent, .noContent), (.timeout, .timeout):
                break
            default:
                XCTFail("Got \(error), expected \(expected)")
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }
}
