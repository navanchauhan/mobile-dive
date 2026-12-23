// Session.sh adds the production Mix connection loop. The synthetic listener
// fails if it receives any work after a rejected foreground check.
import Foundation

@MainActor func checkListenerGate() async throws {
    let call = ListenerProbe()
    call.onConnected = { throw FlightFault.foreground }
    do {
        try await call.connect(account: 0, capture: 0, earlier: nil)
        fatalError("failed foreground validation should end the connection")
    } catch let fault as FlightFault { precondition(fault == .foreground) }
    precondition(call.errors == 0 && call.pump == nil && call.ears?.closed == true)
    print("Passed Mix foreground rejection without retrying the listener or starting the screen pump")
}

@MainActor private final class ListenerProbe {
    typealias GlideAccount = Int
    typealias PhoneCapture = Int
    struct GlideError: Error { static func account(_ text: String) -> Self { Self() } }
    enum RouterVault { static func read() -> String? { "fixture" } }
    struct Setup { let ears = 0 }
    struct Mic { var send: ((Data) -> Void)? }
    final class RouterEars {
        let mayRetry = true
        var closed = false
        init(key: String, model: Int) {}
        func open() async throws {}
        func next() async throws -> String? { fatalError("listener started without validation") }
        func send(_ data: Data) { fatalError() }
        func close() { closed = true }
    }
    let setup = Setup()
    var microphone = Mic(), history = [String](), key = "", capture: Int?
    var ears: RouterEars?, pump: Task<Void, Never>?
    var onConnected: (() async throws -> Void)?, onTrouble: ((String) -> Void)?
    var active = false, errors = 0, mayRejoin = true
    func warm() { fatalError("warmed before validation") }
    func follow() async { fatalError() }
    func listen(_ text: String) { fatalError() }
}
