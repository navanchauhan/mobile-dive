import AppIntents
import Observation

/// One press of the Action button, or a word to Siri. A second one ends the call.
/// It starts whichever AI its owner picked. Saved shortcuts keep the type's name.
struct StartSkydive: AppIntent {
    static let title: LocalizedStringResource = "Start a Call"
    static let description = IntentDescription("Starts a call from the app you’re in. During a call, it ends the call.")
    /// Unfinished setup or missing Wi-Fi brings the app to the front.
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }
    static var allowedExecutionTargets: IntentExecutionTargets { .main }
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor func perform() async throws -> some IntentResult {
        guard let action = try await ControlHost.toggle() else { return .result() }
        if systemContext.currentMode.canContinueInForeground { try await continueInForeground(alwaysConfirm: false) }
        try Task.checkCancellation()
        CallRequest.shared.ask(action)
        return .result()
    }
}

#if os(iOS)
// The same start as the button in Control Center.
extension StartSkydive: AudioRecordingIntent, AudioPlaybackIntent, LiveActivityIntent {}
#endif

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
    enum Action { case setup, start }
    static let shared = CallRequest()
    private(set) var asked: ContinuousClock.Instant?
    private var action: Action = .setup
    func ask(_ action: Action) {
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
