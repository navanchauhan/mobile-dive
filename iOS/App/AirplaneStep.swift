import AppIntents

enum AirplaneChange: String, AppEnum {
    case on, off
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Airplane Mode change" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] { [.on: "On", .off: "Off"] }
}

struct AirplaneStep: AppIntent {
    static let title: LocalizedStringResource = "Wait for Airplane Mode"
    static let description = IntentDescription("Waits until a starting call needs Airplane Mode on or off. The result is yes, or no if it doesn’t, as on Wi-Fi.")
    static var supportedModes: IntentModes { .background }
    static var allowedExecutionTargets: IntentExecutionTargets { .main }
    @Parameter(title: "Change") var change: AirplaneChange
    static var parameterSummary: some ParameterSummary { Summary("Wait until a call needs Airplane Mode \(\.$change)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await ControlHost.waits(for: change) ? "yes" : "no")
    }
}

struct WiFiStep: AppIntent {
    static let title: LocalizedStringResource = "Check Wi-Fi for a Call"
    static let description = IntentDescription("The result is yes if a call can start without Airplane Mode, or no.")
    static var supportedModes: IntentModes { .background }
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: await FlightPath.onWiFi() ? "yes" : "no")
    }
}

struct CallStep: AppIntent {
    static let title: LocalizedStringResource = "Check for a Call"
    static let description = IntentDescription("The result is yes while a call is on, or no.")
    static var supportedModes: IntentModes { .background }
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: await ControlHost.isOnCall() ? "yes" : "no")
    }
}

extension ControlHost {
    static func waits(for change: AirplaneChange) async throws -> Bool {
        let end = ContinuousClock.now + .seconds(25)
        let start = ContinuousClock.now + .seconds(5)
        var began = false
        while ContinuousClock.now < end {
            if !began, ContinuousClock.now > start { return false }
            if live.airplane == change { return true }
            if live.phase == .idle { if began { return false } } else { began = true }
            if ![.idle, .waking].contains(live.phase) { return false }
            try await Task.sleep(for: .milliseconds(100))
        }
        return false
    }
}
