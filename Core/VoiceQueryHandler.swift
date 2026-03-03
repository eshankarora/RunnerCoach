import Foundation
import Speech
import AVFoundation

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - VoiceQueryHandler
// ─────────────────────────────────────────────────────────────────────────────

/// Press-and-hold speech recognition → LLM Q&A → spoken answer.
///
/// Usage:
///   1. Call `startListening()` when the mic button is pressed.
///   2. Call `stopListeningAndAsk(llmClient:speech:snapshot:profileContext:)`
///      when the button is released — transcribes, calls LLM, speaks answer.
@MainActor
final class VoiceQueryHandler: ObservableObject {

    @Published var isListening  = false
    @Published var isThinking   = false
    @Published var transcript   = ""    // live partial transcription
    @Published var lastAnswer   = ""
    @Published var errorMessage: String?

    private var recognizer:   SFSpeechRecognizer?
    private var audioEngine   = AVAudioEngine()
    private var request:      SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    // ── Authorization ─────────────────────────────────────────────────────────

    func requestAuthorization() async -> Bool {
        // Speech recognition permission
        let status = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
        guard status == .authorized else { return false }

        // Microphone permission
        if #available(iOS 17.0, *) {
            let micGranted = await AVAudioApplication.requestRecordPermission()
            return micGranted
        } else {
            return await withCheckedContinuation { cont in
                AVAudioSession.sharedInstance().requestRecordPermission { cont.resume(returning: $0) }
            }
        }
    }

    // ── Recording ─────────────────────────────────────────────────────────────

    func startListening() {
        guard !isListening else { return }
        transcript   = ""
        errorMessage = nil

        recognizer = SFSpeechRecognizer(locale: Locale.current)
        guard let recognizer, recognizer.isAvailable else {
            errorMessage = "Speech recognition unavailable."
            return
        }

        let session = AVAudioSession.sharedInstance()
        do {
            // Duck running audio briefly so the mic picks up the question clearly
            try session.setCategory(.playAndRecord,
                                    mode: .measurement,
                                    options: [.duckOthers, .allowBluetooth])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            errorMessage = "Audio session error: \(error.localizedDescription)"
            return
        }

        request = SFSpeechAudioBufferRecognitionRequest()
        guard let request else { return }
        request.shouldReportPartialResults = true

        let inputNode = audioEngine.inputNode
        let fmt       = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buf, _ in
            self?.request?.append(buf)
        }

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            Task { @MainActor in
                if let result { self.transcript = result.bestTranscription.formattedString }
                if error != nil { self.stopEngine() }
            }
        }

        do {
            audioEngine.prepare()
            try audioEngine.start()
            isListening = true
        } catch {
            errorMessage = "Could not start audio engine."
            stopEngine()
        }
    }

    /// Stop recording and send transcription to LLM. Returns the spoken answer.
    @discardableResult
    func stopListeningAndAsk(
        llmClient:      LLMClient,
        speech:         SpeechSynthesizer,
        snapshot:       TelemetrySnapshot? = nil,
        profileContext: String = ""
    ) async -> String {
        stopEngine()
        let question = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return "" }

        isThinking = true
        defer { isThinking = false }

        do {
            let answer = try await llmClient.askQuestion(
                question:       question,
                profileContext: profileContext,
                snapshot:       snapshot
            )
            lastAnswer = answer
            // Resume normal audio session (unduck) before speaking
            try? AVAudioSession.sharedInstance().setCategory(.playback,
                mode: .spokenAudio, options: [.duckOthers, .allowBluetooth])
            speech.speak(answer)
            return answer
        } catch {
            errorMessage = "Coach unavailable: \(error.localizedDescription)"
            return ""
        }
    }

    // ── Private ───────────────────────────────────────────────────────────────

    private func stopEngine() {
        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine.stop()
        request?.endAudio()
        request          = nil
        recognitionTask?.cancel()
        recognitionTask  = nil
        isListening      = false

        // Restore audio session to playback for TTS
        try? AVAudioSession.sharedInstance().setCategory(.playback,
            mode: .spokenAudio, options: [.duckOthers, .allowBluetooth])
        try? AVAudioSession.sharedInstance().setActive(true)
    }
}
