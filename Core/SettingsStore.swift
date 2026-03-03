import Foundation

/// Persisted user preferences backed by UserDefaults.
/// Injected as an @EnvironmentObject so SwiftUI views react to changes.
final class SettingsStore: ObservableObject {

    /// How often (seconds) the coaching loop fires. Options: 30 / 60 / 120 / 180.
    @Published var cueIntervalSeconds: Double {
        didSet { UserDefaults.standard.set(cueIntervalSeconds, forKey: Keys.cueInterval) }
    }

    /// Coaching personality preset.
    @Published var coachingTone: CoachingTone {
        didSet { UserDefaults.standard.set(coachingTone.rawValue, forKey: Keys.coachingTone) }
    }

    /// When true, only anonymised derived stats are sent to the LLM (no timestamps, no raw series).
    @Published var derivedOnly: Bool {
        didSet { UserDefaults.standard.set(derivedOnly, forKey: Keys.derivedOnly) }
    }

    init() {
        let ud = UserDefaults.standard
        let storedInterval = ud.double(forKey: Keys.cueInterval)
        self.cueIntervalSeconds = storedInterval > 0 ? storedInterval : 60

        let toneRaw = ud.string(forKey: Keys.coachingTone) ?? ""
        self.coachingTone = CoachingTone(rawValue: toneRaw) ?? .calm

        // Default derivedOnly to true (privacy-first)
        self.derivedOnly = ud.object(forKey: Keys.derivedOnly) != nil
            ? ud.bool(forKey: Keys.derivedOnly)
            : true
    }

    private enum Keys {
        static let cueInterval  = "rc.cueInterval"
        static let coachingTone = "rc.coachingTone"
        static let derivedOnly  = "rc.derivedOnly"
    }
}
