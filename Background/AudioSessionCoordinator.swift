import AVFoundation
import OSLog

/// Manages the AVAudioSession lifecycle for the duration of a run,
/// giving "announce notification" behaviour:
///
///   • Between cues  → session active with .mixWithOthers   → music plays at full volume
///   • While speaking → session active with .duckOthers     → music lowers automatically
///   • After cue     → session switches back to .mixWithOthers → music restores immediately
///   • Run ends      → session deactivated with .notifyOthersOnDeactivation
///
/// Keeping the session active the whole time (rather than activate/deactivate per cue)
/// serves two purposes:
///   1. Prevents other apps from fully reclaiming audio focus between cues, which
///      caused unreliable re-activation when competing with YouTube / Safari audio.
///   2. The `audio` background mode keeps the iOS process alive only while an audio
///      session is active; without it the main thread is throttled between cues and
///      coaching intervals are delayed or skipped.
final class AudioSessionCoordinator {

    private static let log = Logger(subsystem: "com.runnercoach", category: "AudioSession")

    /// Called after an audio interruption ends and the session has been re-activated.
    /// Use this to re-queue any utterance that was cancelled mid-flight.
    var onInterruptionEnded: (() -> Void)?

    /// Called when a headphone / audio-route removal is detected so the synthesizer
    /// can retry an utterance that was silenced by the unplug.
    var onRouteRemoved: (() -> Void)?

    private(set) var isActive = false

    private var interruptionObserver: Any?
    private var routeChangeObserver:  Any?

    // MARK: - Lifecycle

    init() {
        registerObservers()
    }

    deinit {
        if let o = interruptionObserver { NotificationCenter.default.removeObserver(o) }
        if let o = routeChangeObserver  { NotificationCenter.default.removeObserver(o) }
    }

    // MARK: - Public API

    /// Call just before an utterance begins.
    /// Activates (or reconfigures) the session with .duckOthers so music lowers.
    func activateForSpeaking() {
        configure(options: [.duckOthers, .allowBluetoothA2DP, .allowBluetoothHFP])
    }

    /// Call after an utterance finishes.
    /// Switches to .mixWithOthers so music resumes at full volume,
    /// while keeping the session active for background reliability.
    func activateIdle() {
        configure(options: [.mixWithOthers, .allowBluetoothA2DP, .allowBluetoothHFP])
    }

    /// Call after an utterance finishes (when the cue queue is empty).
    /// Briefly deactivates with `.notifyOthersOnDeactivation` — this is the signal
    /// that tells YouTube / Spotify to resume at full volume — then immediately
    /// re-activates in idle (.mixWithOthers) mode so the background session stays
    /// alive for the next cue.
    func notifyAndReactivate() {
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            isActive = false
            Self.log.info("Audio session: notified others, reactivating idle.")
        } catch {
            Self.log.error("notifyAndReactivate deactivation failed: \(error.localizedDescription)")
        }
        configure(options: [.mixWithOthers, .allowBluetoothA2DP, .allowBluetoothHFP])
    }

    /// Call when the run ends.
    /// Fully deactivates the session and notifies other apps to restore their volume.
    func deactivate() {
        guard isActive else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            isActive = false
            Self.log.info("Audio session deactivated.")
        } catch {
            Self.log.error("Failed to deactivate audio session: \(error.localizedDescription)")
        }
    }

    // MARK: - Private helpers

    /// Configures the session with the given options and activates it if needed.
    /// Calling this while the session is already active simply updates the options
    /// (iOS applies the change immediately, e.g. ducking starts / stops in real time).
    private func configure(options: AVAudioSession.CategoryOptions) {
        do {
            let session = AVAudioSession.sharedInstance()
            // .playback  – enables the audio background mode
            // .voicePrompt – optimised iOS mix for navigation / coaching prompts
            try session.setCategory(.playback, mode: .voicePrompt, options: options)
            if !isActive {
                try session.setActive(true)
                isActive = true
                Self.log.info("Audio session activated.")
            } else {
                Self.log.info("Audio session options updated: \(options.rawValue).")
            }
        } catch {
            Self.log.error("Audio session configure failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Notification observers

    private func registerObservers() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object:  AVAudioSession.sharedInstance(),
            queue:   .main
        ) { [weak self] note in self?.handleInterruption(note) }

        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object:  AVAudioSession.sharedInstance(),
            queue:   .main
        ) { [weak self] note in self?.handleRouteChange(note) }
    }

    // MARK: - Interruption handling (phone call, Siri, alarm, etc.)

    private func handleInterruption(_ notification: Notification) {
        guard
            let typeValue = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type      = AVAudioSession.InterruptionType(rawValue: typeValue)
        else { return }

        switch type {
        case .began:
            // iOS has forcibly deactivated our session.
            isActive = false
            Self.log.info("Audio session interrupted (began).")

        case .ended:
            let opts = AVAudioSession.InterruptionOptions(
                rawValue: notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            )
            Self.log.info("Audio interruption ended – shouldResume=\(opts.contains(.shouldResume)).")
            if opts.contains(.shouldResume) {
                // Re-activate in idle mode; processQueue() will switch to duckOthers if speaking.
                activateIdle()
                onInterruptionEnded?()
            }

        @unknown default:
            break
        }
    }

    // MARK: - Route change handling (headphone plug / unplug)

    private func handleRouteChange(_ notification: Notification) {
        guard
            let reasonValue = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
            let reason      = AVAudioSession.RouteChangeReason(rawValue: reasonValue)
        else { return }

        Self.log.info("Audio route changed: \(reason.rawValue).")

        if reason == .oldDeviceUnavailable, isActive {
            // Wired headphones were unplugged — audio output was silenced automatically.
            // Signal the synthesizer to retry the current utterance through the speaker.
            onRouteRemoved?()
        }
    }
}
