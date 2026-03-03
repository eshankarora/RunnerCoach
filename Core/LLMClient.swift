import Foundation

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Coaching Tone
// ─────────────────────────────────────────────────────────────────────────────

enum CoachingTone: String, CaseIterable, Identifiable, Codable {
    case calm   = "Calm"
    case strict = "Strict"
    case pro    = "Pro"
    var id: String { rawValue }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Request Model
// ─────────────────────────────────────────────────────────────────────────────

private struct LLMRequest: Encodable {
    struct Message: Encodable {
        let role: String
        let content: String
    }
    let model:       String
    let temperature: Double
    let system:      String
    let messages:    [Message]

    enum CodingKeys: String, CodingKey {
        case model, temperature, system, messages
        case maxTokens = "max_tokens"
    }

    let maxTokens: Int

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(model,       forKey: .model)
        try c.encode(temperature, forKey: .temperature)
        try c.encode(maxTokens,   forKey: .maxTokens)
        try c.encode(system,      forKey: .system)
        try c.encode(messages,    forKey: .messages)
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Response Parsing (supports both Claude and OpenAI shapes)
// ─────────────────────────────────────────────────────────────────────────────

private struct LLMResponse: Decodable {
    let content: String?

    // Claude: { "content": [{"type":"text","text":"..."}] }
    private struct AnthropicBlock: Decodable {
        let type: String?
        let text: String?
    }

    // OpenAI: { "choices": [{"message":{"content":"..."}}] }
    private struct OAIChoice: Decodable {
        struct Msg: Decodable { let content: String? }
        let message: Msg?
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: RawKey.self)

        if let blocks = try? container.decode([AnthropicBlock].self, forKey: RawKey("content")) {
            content = blocks.first(where: { $0.type == "text" })?.text
            return
        }
        if let choices = try? container.decode([OAIChoice].self, forKey: RawKey("choices")) {
            content = choices.first?.message?.content
            return
        }
        content = nil
    }
}

private struct RawKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ s: String)                { stringValue = s }
    init?(stringValue s: String)     { stringValue = s }
    init?(intValue: Int)             { return nil }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Redactor (privacy enforcement)
// ─────────────────────────────────────────────────────────────────────────────

/// Converts a TelemetrySnapshot into a plain-text prompt payload.
/// When derivedOnly is true, no timestamps, raw GPS, or identifiers are included.
enum Redactor {
    static func payload(from snapshot: TelemetrySnapshot, cues: [String]) -> String {
        let hr       = String(format: "%.0f", snapshot.heartRate)
        let pace     = formatPace(snapshot.pace)
        let avgPace  = formatPace(snapshot.averagePace)
        let cad      = snapshot.cadence.map { String(format: "%.0f", $0) } ?? "n/a"
        let dist     = String(format: "%.2f", snapshot.distanceKm)
        let drift    = String(format: "%.1f", snapshot.hrDriftProxy)
        let goal     = snapshot.goal.rawValue.lowercased()
        let recent   = cues.suffix(3).joined(separator: ", ")

        var parts = """
        current_hr=\(hr); \
        pace_min_per_km=\(pace); \
        avg_pace_min_per_km=\(avgPace); \
        cadence_spm=\(cad); \
        distance_km=\(dist); \
        hr_trend=\(snapshot.hrTrend.rawValue); \
        pace_trend=\(snapshot.paceTrend.rawValue); \
        cadence_trend=\(snapshot.cadenceTrend.rawValue); \
        hr_drift_proxy=\(drift); \
        goal=\(goal)
        """

        // Include race context when a target distance is set
        if snapshot.targetDistanceKm > 0 {
            let target    = String(format: "%.1f", snapshot.targetDistanceKm)
            let remaining = String(format: "%.2f", snapshot.remainingDistanceKm)
            let progress  = Int((snapshot.distanceKm / snapshot.targetDistanceKm) * 100)
            parts += "; target_km=\(target); remaining_km=\(remaining); progress_pct=\(progress)"
        }

        parts += "; last_cues=[\(recent)]"
        return parts
    }

    private static func formatPace(_ minPerKm: Double) -> String {
        guard minPerKm > 0, minPerKm.isFinite else { return "0:00" }
        let m = Int(minPerKm)
        let s = Int((minPerKm - Double(m)) * 60)
        return String(format: "%d:%02d", m, s)
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Errors
// ─────────────────────────────────────────────────────────────────────────────

enum LLMError: Error, LocalizedError {
    case missingAPIKey
    case httpError(Int)
    case noContent
    case timeout
    case networkError(Error)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:        return "API key not configured — check Secrets.plist."
        case .httpError(let code):  return "LLM API returned HTTP \(code)."
        case .noContent:            return "LLM returned an empty response."
        case .timeout:              return "LLM request timed out."
        case .networkError(let e):  return e.localizedDescription
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - LLMClient
// ─────────────────────────────────────────────────────────────────────────────

/// Sends telemetry to an LLM REST API and returns a short coaching cue.
/// Supports Claude (Anthropic) and OpenAI-compatible endpoints.
/// Thread-safe: async/await; all callers should be on a task context.
final class LLMClient {

    // ── Config ────────────────────────────────────────────────────────────────
    struct Config {
        var apiKey:         String
        var baseURL:        URL
        var modelID:        String
        var timeoutSeconds: Double       = 8
        var maxRetries:     Int          = 1
        var coachingTone:   CoachingTone = .calm
    }

    private let config:  Config
    private let session: URLSession

    // ── Init ──────────────────────────────────────────────────────────────────

    init(config: Config, urlSession: URLSession? = nil) {
        self.config = config
        if let urlSession {
            self.session = urlSession
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest  = config.timeoutSeconds
            cfg.timeoutIntervalForResource = config.timeoutSeconds + 5
            self.session = URLSession(configuration: cfg)
        }
    }

    convenience init(appConfig: AppConfig, tone: CoachingTone = .calm) {
        self.init(config: Config(
            apiKey:       appConfig.apiKey,
            baseURL:      appConfig.baseURL,
            modelID:      appConfig.modelID,
            coachingTone: tone
        ))
    }

    // ── Main entry point ─────────────────────────────────────────────────────

    func fetchCoachingCue(
        snapshot:       TelemetrySnapshot,
        recentCues:     [String],
        derivedOnly:    Bool,
        profileContext: String       = "",
        tone:           CoachingTone? = nil   // override; defaults to config value
    ) async throws -> String {
        let payload     = Redactor.payload(from: snapshot, cues: recentCues)
        let activeTone  = tone ?? config.coachingTone   // always uses latest setting

        let request = LLMRequest(
            model:       config.modelID,
            temperature: 0.4,
            system:      systemPrompt(for: activeTone, profileContext: profileContext),
            messages:    [.init(role: "user", content: payload)],
            maxTokens:   120
        )

        return try await withRetry(maxAttempts: config.maxRetries + 1) {
            try await self.post(request: request)
        }
    }

    /// Answers a one-off spoken question from the runner.
    /// Returns a short spoken-word answer (≤ 2 sentences).
    func askQuestion(
        question:       String,
        profileContext: String = "",
        snapshot:       TelemetrySnapshot? = nil
    ) async throws -> String {
        // Build a brief context string from live telemetry if available
        var context = ""
        if let s = snapshot {
            context = " (current: HR \(Int(s.heartRate)) bpm, pace \(Int(s.pace)):\(String(format: "%02d", Int((s.pace.truncatingRemainder(dividingBy: 1)) * 60)))/km, dist \(String(format: "%.1f", s.distanceKm)) km)"
        }
        let sysPrompt = "You are a running coach answering a quick spoken question from a runner mid-run. Be concise — 1 to 2 short sentences, suitable for spoken audio. No lists. No markdown.\(profileContext.isEmpty ? "" : "\n\n" + profileContext)"
        let userMsg   = question + context

        let request = LLMRequest(
            model:       config.modelID,
            temperature: 0.5,
            system:      sysPrompt,
            messages:    [.init(role: "user", content: userMsg)],
            maxTokens:   80
        )
        return try await post(request: request)
    }

    // ── Private ───────────────────────────────────────────────────────────────

    private func post(request: LLMRequest) async throws -> String {
        var urlRequest = URLRequest(url: config.baseURL)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")

        // Claude / Anthropic headers
        urlRequest.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
        urlRequest.setValue("2023-06-01",  forHTTPHeaderField: "anthropic-version")
        // Only send Authorization header for non-Anthropic (OpenAI-compatible) endpoints.
        // Sending it to Anthropic causes a 400 because they reject unknown auth schemes.
        if !(config.baseURL.host?.contains("anthropic.com") ?? false) {
            urlRequest.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        }

        urlRequest.httpBody = try JSONEncoder().encode(request)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: urlRequest)
        } catch let error as URLError where error.code == .timedOut {
            throw LLMError.timeout
        } catch {
            throw LLMError.networkError(error)
        }

        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            // Log full body so the exact Anthropic error is visible in Xcode console.
            let body = String(data: data, encoding: .utf8) ?? "<unreadable body>"
            print("🔴 LLM HTTP \(http.statusCode): \(body)")
            throw LLMError.httpError(http.statusCode)
        }

        let parsed = try JSONDecoder().decode(LLMResponse.self, from: data)
        guard let text = parsed.content, !text.isEmpty else { throw LLMError.noContent }

        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Retry with jittered exponential backoff.
    private func withRetry<T>(maxAttempts: Int, operation: () async throws -> T) async throws -> T {
        var lastError: Error?
        for attempt in 0..<maxAttempts {
            do {
                return try await operation()
            } catch {
                lastError = error
                if attempt < maxAttempts - 1 {
                    let jitter = Double.random(in: 1.0...3.0)
                    try? await Task.sleep(nanoseconds: UInt64(jitter * 1_000_000_000))
                }
            }
        }
        throw lastError!
    }

    private func systemPrompt(for tone: CoachingTone, profileContext: String = "") -> String {
        let raceContext = "When target_km and remaining_km are provided, use them for race-aware pacing: warn if avg pace is too fast or too slow for the remaining distance, and give encouragement tied to race milestones (halfway, final 5km, final km, etc.)."

        let base: String
        switch tone {
        case .calm:
            base = "You are a calm, encouraging running coach. Give 1–2 short sentences of audio coaching that are safe, non-medical, and clear to hear while running. No lists or formatting. \(raceContext)"
        case .strict:
            base = "You are a direct, no-nonsense running coach. One sentence only. No filler. Just the essential cue. \(raceContext)"
        case .pro:
            base = "You are an elite running coach. Give technical 1–2 sentence cues: HR zone management, cadence targets, stride mechanics, aerobic drift cues. \(raceContext)"
        }

        // Append runner-specific context when available so Claude knows who it's coaching.
        guard !profileContext.isEmpty else { return base }
        return base + "\n\n" + profileContext
    }
}
