import AVFoundation
import Foundation

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - SilentLooper
// ─────────────────────────────────────────────────────────────────────────────

/// Loops an inaudible audio file for the duration of a run.
///
/// Why this exists:
///   Apple's AVSpeechSynthesizer has a hard limitation:
///   "When your app moves to the background, AVSpeechSynthesizer can't start
///    synthesizing new speech." — it can only CONTINUE if it was already speaking
///    when the app was backgrounded.
///
///   The workaround is to keep an AVAudioPlayer playing (even silence) the whole
///   run. iOS sees the app as "actively producing audio", which allows
///   AVSpeechSynthesizer to start new utterances in background. This is the same
///   technique used by navigation apps and run-coaching apps on the App Store.
private final class SilentLooper {

    private var player: AVAudioPlayer?

    func start() {
        guard player?.isPlaying != true else { return }
        guard let url = silenceFileURL() else { return }
        do {
            let p = try AVAudioPlayer(contentsOf: url)
            p.numberOfLoops = -1   // loop forever
            p.volume        = 0.001 // inaudible but non-zero (some iOS versions need > 0)
            p.prepareToPlay()
            p.play()
            player = p
        } catch {
            print("SilentLooper: failed to start – \(error)")
        }
    }

    /// Call after a brief audio-session deactivation/reactivation cycle to
    /// restart the player (setActive(false) pauses all players in the app).
    func resumeIfNeeded() {
        guard let p = player, !p.isPlaying else { return }
        p.play()
    }

    func stop() {
        player?.stop()
        player = nil
    }

    // Generates a 1-second mono silent CAF file in the temp directory.
    // The file is reused on subsequent calls.
    private func silenceFileURL() -> URL? {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("rc_silence.caf")
        if FileManager.default.fileExists(atPath: url.path) { return url }

        guard
            let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)
        else { return nil }
        buffer.frameLength = 44100   // 1 second of silence (zero-initialised PCM data)

        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        } catch {
            print("SilentLooper: failed to create silence file – \(error)")
            return nil
        }
        return url
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - SpeechSynthesizer
// ─────────────────────────────────────────────────────────────────────────────

/// AVSpeechSynthesizer wrapper that delivers coaching cues with
/// "announce notification" audio behaviour:
///
///   Between cues   → session active, .mixWithOthers  → music at full volume
///   While speaking → session active, .duckOthers     → music lowers
///   Cue ends       → notifyAndReactivate()            → music resumes immediately
///   Run ends       → session deactivated              → music at full volume
///
/// Background TTS is kept alive by SilentLooper (see above).
/// Call `beginRun()` when a run starts and `stopAll()` when it ends.
@MainActor
final class SpeechSynthesizer: NSObject, ObservableObject {

    @Published var isSpeaking = false

    private let synthesizer      = AVSpeechSynthesizer()
    private let audioCoordinator = AudioSessionCoordinator()
    private let silentLooper     = SilentLooper()
    private var queue: [String]  = []

    /// Text currently being synthesised; saved so an external interruption
    /// can re-queue it for automatic replay on recovery.
    private var inFlightText: String?

    /// Set true inside stopAll() so didCancel knows not to re-queue.
    private var stoppingIntentionally = false

    override init() {
        super.init()
        synthesizer.delegate = self

        audioCoordinator.onInterruptionEnded = { [weak self] in
            self?.silentLooper.resumeIfNeeded()
            self?.processQueue()
        }

        audioCoordinator.onRouteRemoved = { [weak self] in
            self?.processQueue()
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Run lifecycle
    // ─────────────────────────────────────────────────────────────────────────

    /// Call when a run starts (before the app may be backgrounded).
    /// Activates the audio session in idle mode and starts the silent looper
    /// so AVSpeechSynthesizer can speak in background throughout the run.
    func beginRun() {
        audioCoordinator.activateIdle()
        silentLooper.start()
    }

    /// Call when a run ends.
    /// Stops all speech, the silent looper, and deactivates the audio session
    /// (which notifies music apps to resume at full volume).
    func stopAll() {
        stoppingIntentionally = synthesizer.isSpeaking
        inFlightText = nil
        queue.removeAll()
        synthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
        silentLooper.stop()
        audioCoordinator.deactivate()
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Public API
    // ─────────────────────────────────────────────────────────────────────────

    /// Enqueue text for speech. Duplicate entries are coalesced.
    func speak(_ text: String) {
        guard !text.isEmpty else { return }
        guard !queue.contains(text), inFlightText != text else { return }
        queue.append(text)
        processQueue()
    }

    /// Plays a short test phrase — useful for the "Speak Test" button.
    func speakTest() {
        speak("Runner Coach is ready. Lace up and let's go.")
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Private
    // ─────────────────────────────────────────────────────────────────────────

    private func processQueue() {
        guard !queue.isEmpty, !synthesizer.isSpeaking else { return }

        let text = queue.removeFirst()
        inFlightText = text

        // Switch to .duckOthers — music lowers before the first word is spoken.
        audioCoordinator.activateForSpeaking()

        let utterance             = AVSpeechUtterance(string: text)
        utterance.voice           = AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate            = 0.48
        utterance.pitchMultiplier = 1.0
        utterance.volume          = 0.9
        utterance.postUtteranceDelay = 0.4

        isSpeaking = true
        synthesizer.speak(utterance)
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - AVSpeechSynthesizerDelegate
// ─────────────────────────────────────────────────────────────────────────────

extension SpeechSynthesizer: AVSpeechSynthesizerDelegate {

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didFinish utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in
            self.inFlightText = nil
            self.isSpeaking   = !self.queue.isEmpty

            if self.queue.isEmpty {
                // No more cues queued.
                // notifyAndReactivate() sends `.notifyOthersOnDeactivation` which is the
                // signal that tells YouTube / Spotify to resume, then immediately
                // re-activates in .mixWithOthers so the background session stays alive.
                self.audioCoordinator.notifyAndReactivate()
                // The brief setActive(false) in notifyAndReactivate pauses AVAudioPlayer;
                // restart the silent looper so background TTS stays enabled.
                self.silentLooper.resumeIfNeeded()
            }

            self.processQueue()   // picks up next cue if any (ducks again)
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didCancel utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in
            if self.stoppingIntentionally {
                // Our own stopAll() triggered this — session already cleaned up there.
                self.stoppingIntentionally = false
                self.isSpeaking = false
                return
            }

            // External cancellation (phone call, Siri, headphone unplug, etc.).
            // Re-queue the text so it replays when the session recovers.
            if let text = self.inFlightText {
                self.queue.insert(text, at: 0)
                self.inFlightText = nil
            }
            self.isSpeaking = false
            // The coordinator's onInterruptionEnded / onRouteRemoved callbacks will
            // call processQueue() once the session is ready again.
        }
    }
}
