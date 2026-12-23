import Foundation

/// One live sharing session only. Never store a PID or app identifier in task
/// memory. A launch receipt alone does not show which app the owner is using.
struct ReturnPlace {
    struct App: Equatable {
        let bundle: String
        let pid: Int32
    }
    enum Destination: Equatable {
        case unknown, home, opening(App), verified(App)
    }
    private(set) var destination = Destination.unknown
    private var issued = 0.0
    private var seen = 0.0
    private var left: Double?

    mutating func opened(_ bundle: String?, pid: Int32?, at now: Double) {
        self = ReturnPlace()
        guard let bundle, !bundle.isEmpty, let pid, pid > 0,
              pid != ProcessInfo.processInfo.processIdentifier else { return }
        destination = .opening(App(bundle: bundle, pid: pid))
        issued = now
    }

    mutating func home() {
        self = ReturnPlace()
        destination = .home // A deliberate request, never a return instruction.
    }

    /// Consult every sample, even during the navigation animation grace period.
    mutating func observe(_ pid: Int32, since sample: Double, at now: Double) {
        let own = ProcessInfo.processInfo.processIdentifier
        guard sample >= issued else { return }
        switch destination {
        case .unknown: return
        case .home:
            // No identity is inferred for SpringBoard.
            return
        case .opening(let app):
            guard now - issued < 3, pid == app.pid else { self = ReturnPlace(); return }
            destination = .verified(app)
        case .verified(let app):
            if pid == own {
                if left == nil { left = now }
                if target(at: now) == nil { self = ReturnPlace() }
                return
            }
            guard pid == app.pid else { self = ReturnPlace(); return }
        }
        seen = now
        left = nil
    }

    func target(at now: Double) -> App? {
        guard case .verified(let app) = destination,
              (left ?? now) - seen < 2, now - seen < 90 else { return nil }
        return app
    }
}
