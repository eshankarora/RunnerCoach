import Foundation

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Supporting Enums
// ─────────────────────────────────────────────────────────────────────────────

enum Gender: String, CaseIterable, Identifiable, Codable {
    case male           = "Male"
    case female         = "Female"
    case nonBinary      = "Non-binary"
    case preferNotToSay = "Prefer not to say"
    var id: String { rawValue }
}

enum FitnessLevel: String, CaseIterable, Identifiable, Codable {
    case beginner     = "Beginner"      // just starting, < 20 km/wk
    case recreational = "Recreational"  // casual, 20–40 km/wk
    case intermediate = "Intermediate"  // regular with race experience
    case advanced     = "Advanced"      // high-volume, competitive
    case elite        = "Elite"         // professional / top amateur

    var id: String { rawValue }

    var description: String {
        switch self {
        case .beginner:     return "Just starting out, runs 1–2× per week"
        case .recreational: return "Casual runner, 3–4× per week"
        case .intermediate: return "Regular runner with race experience"
        case .advanced:     return "High-volume, competitive training"
        case .elite:        return "Elite / professional competitor"
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - UserProfile
// ─────────────────────────────────────────────────────────────────────────────

/// Manually-entered runner identity. Persisted to UserDefaults.
struct UserProfile: Codable {
    var name:         String       = ""
    var age:          Int          = 0
    var gender:       Gender       = .preferNotToSay
    var weightKg:     Double       = 0      // 0 = not provided
    var fitnessLevel: FitnessLevel = .recreational

    /// True when the user has entered at least a name or age.
    var hasData: Bool { !name.isEmpty || age > 0 }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - UserProfileStore
// ─────────────────────────────────────────────────────────────────────────────

final class UserProfileStore: ObservableObject {

    @Published var profile: UserProfile = UserProfile()

    private let key = "rc.userProfile"

    init() { load() }

    func save() {
        guard let data = try? JSONEncoder().encode(profile) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    private func load() {
        guard
            let data    = UserDefaults.standard.data(forKey: key),
            let decoded = try? JSONDecoder().decode(UserProfile.self, from: data)
        else { return }
        profile = decoded
    }
}
