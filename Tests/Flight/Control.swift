import AppIntents
import Foundation

@MainActor enum ControlHost {
    static var presses=[CallDestination]()
    static func press(_ target:CallDestination) async throws { presses.append(target) }
    static var ready=false
    static func toggle() async throws -> CallRequest.Action? { ready ? nil : .setup }
}

/// Dispatch the same actions as WidgetKit without opening a call or
/// querying any real account, device, or shared Keychain state.
@main struct CallControlChecks {
    @MainActor static func main() async throws {
        let keep = RouteLaunch.control(allowSwitch:false)
        let replace = RouteLaunch.control(allowSwitch:true)
        for launch in [keep,replace,.app] {
            precondition(launch.choose(occupied:true,returns:true,enabled:nil,onDemand:false) == .share)
            precondition(launch.choose(occupied:false,returns:false,enabled:true,onDemand:false) == .start)
        }
        for launch in [keep,replace] {
            precondition(launch.choose(occupied:false,returns:false,enabled:nil,onDemand:false) == .permission)
            precondition(launch.choose(occupied:false,returns:false,enabled:true,onDemand:true) == .permission)
        }
        precondition(keep.choose(occupied:true,returns:false,enabled:true,onDemand:false) == .occupied)
        precondition(keep.choose(occupied:false,returns:false,enabled:false,onDemand:false) == .permission)
        precondition(replace.choose(occupied:true,returns:false,enabled:false,onDemand:false) == .start)
        precondition(RouteLaunch.app.choose(occupied:false,returns:false,enabled:nil,onDemand:false) == .start)
        print("PASS 14 route decisions: returning VPN, disabled switch, approved replacement, missing and on-demand profiles")
        let requests = CallRequest.shared
        let suite = "control-test-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        precondition(ControlVPN.maySwitch(in: defaults))
        precondition(defaults.object(forKey: ControlVPN.key) == nil)
        defaults.set(false,forKey: ControlVPN.key)
        precondition(!ControlVPN.maySwitch(in: UserDefaults(suiteName: suite)!))
        defaults.set(true,forKey: ControlVPN.key)
        precondition(ControlVPN.maySwitch(in: defaults))
        precondition(requests.take() == nil)
        precondition(DiveControlIntent.supportedModes == .background)
        precondition(DiveControlIntent.allowedExecutionTargets == .main)
        _ = try await DiveControlIntent(.start).perform()
        _ = try await DiveControlIntent(.stop).perform()
        _ = try await DiveControlIntent(.stop).perform()
        _ = try await DiveControlIntent(.refresh).perform()
        precondition(ControlHost.presses == [.start,.stop,.stop,.refresh] && requests.take() == nil)
        await checkControlSync()
        requests.ask(.start)
        precondition(requests.take() == .start && requests.take() == nil)
        _ = try await StartSkydive().perform()
        precondition(requests.take() == .setup && requests.take() == nil)
        // Once setup is done, the call starts or ends without opening the app.
        ControlHost.ready=true
        _ = try await StartSkydive().perform()
        precondition(requests.take() == nil)
        var gate=ControlFrontGate()
        let own=ProcessInfo.processInfo.processIdentifier
        let one:Int32=own == 17 ? 21:17, two:Int32=own == 18 ? 22:18
        for invalid:Int32? in [nil,0,-1,own] {
            precondition(gate.sample(invalid,at:0) == nil && gate.sample(invalid,at:1) == nil)
        }
        precondition(gate.sample(one,at:2) == nil)
        precondition(gate.sample(two,at:2.4) == nil)
        precondition(gate.sample(nil,at:2.7) == nil)
        precondition(gate.sample(two,at:3) == nil)
        precondition(gate.sample(two,at:3.2) == nil)
        precondition(gate.sample(two,at:3.3) == two)
        precondition(gate.sample(two,at:3.4) == two)
        precondition(gate.sample(two,at:3.8) == nil) // Signaling stopped producing timely samples.
        precondition(gate.sample(one,at:4) == nil)
        precondition(gate.sample(one,at:4.1) == nil)
        precondition(gate.sample(one,at:4.2) == nil)
        precondition(gate.sample(one,at:4.3) == one)
        precondition(gate.sample(own,at:4.31) == nil)
        precondition(gate.sample(one,at:4.32) == nil)
        print("PASS background button, explicit stop, original shortcut and stable foreground")
    }

    @MainActor static func checkControlSync() async {
        var writes = [CallControl](), reloads = 0, writable = true
        var acknowledged = false, retries = 0, answerAfter = 1
        let control = CallControlSync(save: { writes.append($0); return writable },
                                      reload: { reloads += 1 },
                                      requestIdleRead: { retries = 0; acknowledged = answerAfter == 0; return true },
                                      idleWasRead: { acknowledged },
                                      retry: { retries += 1; acknowledged = retries >= answerAfter },
                                      delays: [.zero, .zero, .zero])
        for phase: SoloPhase in [.waking, .testing, .stopping, .idle] {
            control.update(phase, checking: true)
        }
        precondition(writes.isEmpty && control.state.action == .start)
        for phase: SoloPhase in [.waking, .sharing, .connecting] {
            control.update(phase, checking: false)
        }
        precondition(writes == [.starting] && control.state.action == .stop)
        control.update(.live, checking: false)
        control.publish(renewal: true)
        precondition(writes == [.starting, .live, .live] && reloads == 2)
        control.update(.stopping, checking: false)
        precondition(control.state.action == .refresh && writes.last == .stopping)
        control.update(.idle, checking: false)
        precondition(writes.last == .idle && reloads == 4)
        await control.pending?.value
        precondition(retries == 1 && control.state.action == .start)
        for expected in [0, 2, 10] {
            answerAfter = expected
            control.update(.live, checking: false)
            control.update(.stopping, checking: false)
            control.update(.idle, checking: false)
            await control.pending?.value
            precondition(retries == min(expected, 3))
        }

        // Cancel the picker, then immediately start again. An old idle
        // retry must never clear the new state or issue a stale reload.
        control.update(.sharing, checking: false)
        control.update(.stopping, checking: false)
        writable = false
        control.update(.idle, checking: false)
        let old = control.pending
        writable = true
        control.update(.waking, checking: false)
        let count = reloads
        await old?.value
        precondition(writes.last == .starting && reloads == count && retries == 0)

        // Retry a transient Keychain error. On unlock a fresh
        // publication can also repair a persistent failure.
        control.update(.stopping, checking: false)
        answerAfter = 1
        writable = false
        control.update(.idle, checking: false)
        writable = true
        await control.pending?.value
        precondition(writes.suffix(3) == [.stopping, .idle, .idle])
        control.publish()
        precondition(writes.last == .idle && control.pending == nil)

        let now = Date()
        for (phase, lifetime): (CallControl, Double) in [(.starting, 180), (.live, 90), (.stopping, 15)] {
            let sample = CallControl.Snapshot(phase: phase, time: now)
            precondition(sample.value(at: now.addingTimeInterval(-1)) == .idle)
            precondition(sample.value(at: now.addingTimeInterval(lifetime-1)) == phase)
            precondition(sample.value(at: now.addingTimeInterval(lifetime)) == .idle)
        }
        print("PASS control shutdown, idle confirmation, rapid restart, Keychain retry and expiry")
    }
}
