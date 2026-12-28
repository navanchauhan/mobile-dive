import AppIntents

@MainActor enum FlightPath {
    static var wifi = true
    static func onWiFi() async -> Bool { wifi }
}
@MainActor final class Call {
    var phase = SoloPhase.idle
    var airplane: AirplaneChange?
}
@MainActor enum ControlHost {
    static let live = Call()
    static func isOnCall() async -> Bool { live.phase != .idle }
}

@main struct Steps {
    @MainActor static func main() async throws {
        let live = ControlHost.live
        func after(_ wait: Int, _ change: @escaping @MainActor () -> Void) {
            Task { try? await Task.sleep(for: .milliseconds(wait)); change() }
        }
        func answer(_ step: some AppIntent) async throws -> String? {
            (try await step.perform() as? any ReturnsValue<String>)?.value
        }

        var result = try await answer(WiFiStep())
        precondition(result == "yes")
        FlightPath.wifi = false
        result = try await answer(WiFiStep())
        precondition(result == "no")

        result = try await answer(CallStep())
        precondition(result == "no")
        live.phase = .live
        result = try await answer(CallStep())
        precondition(result == "yes")

        var asked = try await ControlHost.waits(for: .on)
        precondition(!asked, "A call that is already live needs no change")

        live.phase = .idle
        after(200) { live.phase = .waking }
        after(500) { live.airplane = .on }
        asked = try await ControlHost.waits(for: .on)
        precondition(asked)

        after(300) { live.airplane = .off }
        asked = try await ControlHost.waits(for: .off)
        precondition(asked)

        live.airplane = nil
        after(300) { live.phase = .idle }
        asked = try await ControlHost.waits(for: .on)
        precondition(!asked, "A call that ended must not leave Airplane Mode on")

        let began = ContinuousClock.now
        asked = try await ControlHost.waits(for: .on)
        precondition(!asked && ContinuousClock.now - began < .seconds(8), "Nothing started")
        print("Passed the shortcut steps for Wi-Fi, a call and Airplane Mode")
    }
}
