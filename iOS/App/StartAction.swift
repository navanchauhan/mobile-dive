import AppIntents
import Observation

/// One press of the Action button, or a word to Siri. A second one ends the call.
/// It starts whichever AI its owner picked. Saved shortcuts keep the type's name.
struct StartSkydive: AppIntent {
    static let title: LocalizedStringResource = "Start a Call"
    static let description = IntentDescription("Opens Mobile Dive and starts a call. During a call, it ends the call.")
    /// Shortcuts keep the full in-app setup and sharing flow.
    static var supportedModes: IntentModes { .foreground }
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    func perform() async throws -> some IntentResult {
        await CallRequest.shared.ask()
        return .result()
    }
}

struct DiveShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartSkydive(),
            phrases: ["Start \(.applicationName)", "Start a call with \(.applicationName)", "Talk to \(.applicationName)"],
            shortTitle: "Start a Call",
            systemImageName: "mic.fill")
    }
    static let shortcutTileColor: ShortcutTileColor = .navy
}

/// Carries a press to the home screen, which may still be opening.
@MainActor @Observable final class CallRequest {
    enum Action { case toggle, start }
    static let shared = CallRequest()
    private(set) var asked: ContinuousClock.Instant?
    private var action: Action = .toggle
    func ask(_ action: Action = .toggle) {
        self.action = action
        asked = .now
    }
    /// Consume each request once, ignoring stale presses.
    func take() -> Action? {
        defer { asked = nil }
        guard let asked, .now - asked < .seconds(10) else { return nil }
        return action
    }
}
