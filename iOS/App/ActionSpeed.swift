import Foundation

/// Device input only. Never included in a provider request.
enum ActionSpeed: String, CaseIterable, Sendable {
    case deliberate = "Deliberate", balanced = "Balanced", fast = "Fast"

    static let key = "flight.actionSpeed"
    static func selected(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .balanced
    }

    var gap: TimeInterval {
        switch self { case .deliberate: 0.42; case .balanced: 0.18; case .fast: 0 }
    }
    var typingGap: TimeInterval {
        switch self { case .deliberate: 0.095; case .balanced: 0.045; case .fast: 0 }
    }
    /// A second bound, in addition to the existing UTF-8 byte limit.
    var characters: Int {
        switch self { case .deliberate: 16; case .balanced: 32; case .fast: 120 }
    }
}
