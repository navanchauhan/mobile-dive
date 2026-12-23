import Foundation
import CoreGraphics

extension SessionChecks {
    /// Production delivery and Mix loop with a synthetic display and uptime.
    static func paceChecks(_ original: CGImage) async throws {
        let suite = "pace-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        precondition(ActionSpeed.selected(in: defaults) == .balanced)
        defaults.set("unknown", forKey: ActionSpeed.key)
        precondition(ActionSpeed.selected(in: defaults) == .balanced)
        let changed = sample([("Second page", 0.4), ("Next", 0.7)])
        let tap = Gesture.tap(0.3, 0.7)
        func fixture(_ speed: ActionSpeed) -> TestSession {
            let line = TestSession()
            line.frame = original
            line.clock = 10
            line.pace = ActionPace(speed)
            line.perform = { [unowned line] in try await line.deliver($0,id:line.ticket) }
            line.present()
            return line
        }
        func ms(_ d: Double) -> Int { Int((d * 1000).rounded()) }
        for speed in ActionSpeed.allCases {
            defaults.set(speed.rawValue, forKey: ActionSpeed.key)
            precondition(ActionSpeed.selected(in: UserDefaults(suiteName: suite)!) == speed)
            let line = fixture(speed)
            var times = [Double]()
            line.driver!.onIssue = { [unowned line] in times.append(line.now) }
            let start = line.now
            // Same PID, unchanged first frame. A transition appears 150 ms later.
            line.onPause = { [unowned line] in
                if line.now - start >= 0.149 { line.frame = changed }
            }
            let chain = await line.deliverMix([tap,tap])
            precondition(!chain && times.count == 1 && line.revision == 2)
            precondition(line.changed >= start+0.229 && line.changed < start+0.3)
            let settled = ms(line.now-start)
            line.pump()
            let fresh = await line.deliverMix([tap])
            precondition(fresh && times.count == 2)
            let delayed = ms(times[1]-times[0])
            precondition(delayed == max(settled,ms(speed.gap)))

            let keys = fixture(speed)
            let text = String(repeating:"a",count:96)
            var strokes = "", stamps = [Double]()
            keys.driver!.onIssue = { [unowned keys] in
                guard case .text(let part) = keys.driver!.last else { fatalError() }
                strokes += part
                stamps.append(keys.now)
            }
            let typed = try await keys.deliver(.text(text),id:keys.ticket)
            let gaps = zip(stamps.dropFirst(),stamps).map { ms($0-$1) }
            precondition(typed && strokes == text && keys.revision == 1)
            precondition(stamps.count == (speed == .deliberate ? 6 : speed == .balanced ? 3 : 1))
            precondition(gaps.allSatisfy { $0 == ms(speed.typingGap) })
            let focus = fixture(speed)
            focus.tapped = focus.now
            focus.pace.received(tap,at:focus.now)
            let focused = try await focus.deliver(.text("x"),id:focus.ticket)
            precondition(focused && ms(focus.now-focus.tapped) == max(200,ms(speed.gap)))

            let real = fixture(speed)
            real.clock = nil
            real.wallTime = true
            let first = try await real.deliver(.erase,id:real.ticket)
            let next = try await real.deliver(tap,id:real.ticket)
            let wall = real.driver!.times
            precondition(first && next && wall.count == 2 && wall[1]-wall[0] >= speed.gap)
            let keyboard = fixture(speed)
            keyboard.clock = nil
            keyboard.wallTime = true
            let complete = try await keyboard.deliver(.text(text),id:keyboard.ticket)
            let actual = keyboard.driver!.times
            let measured = zip(actual.dropFirst(),actual).map { ms($0-$1) }
            precondition(complete && actual.count == stamps.count && measured.allSatisfy { $0 >= ms(speed.typingGap) })
            print("PASS pace \(speed.rawValue) mock erase→tap \(ms(wall[1]-wall[0]))ms wall, delayed tap→fresh tap \(delayed)ms virtual, settled \(settled)ms, 96 characters in \(stamps.count) chunk(s), gaps \(gaps)ms virtual and \(measured)ms wall")

            let queued = fixture(speed)
            queued.lastFrameAt = queued.now
            let ids = ["one","stale"]
            try await queued.message(ready(ids))
            precondition(queued.driver!.attempts == 1 && !queued.scene.shown)
            queued.pump()
            precondition(!queued.scene.shown)
            queued.frame = changed
            queued.now += 0.1
            queued.lastFrameAt = queued.now
            queued.pump()
            precondition(queued.scene.shown)
            try await queued.message(ready(ids))
            precondition(queued.driver!.attempts == 1)
        }

        // Re-reading one changed frame, or flashing back to the initial
        // screen, cannot meet the two-observation condition.
        let a = ScreenPatch.outline(original), b = ScreenPatch.outline(changed)
        var barrier = ScreenTransition(before:a,issued:10)
        precondition(!barrier.settled(a,captured:10.1))
        precondition(!barrier.settled(b,captured:10.2))
        precondition(!barrier.settled(b,captured:10.2))
        precondition(!barrier.settled(a,captured:10.3))
        precondition(!barrier.settled(b,captured:10.4))
        precondition(barrier.settled(b,captured:10.5))

        for reason in ["stop","rejoin","rotation","revision","foreground","repair","approval","timeout","blank","page","driver","cancel"] {
            let line = fixture(.deliberate)
            line.pace.received(tap,at:line.now)
            line.onPause = { [unowned line] in
                switch reason {
                case "stop": line.ended = true
                case "rejoin": line.replacement = TestSession()
                case "rotation": line.driver!.pose = 1
                case "revision": line.revision += 1
                case "foreground": line.pid += 1
                case "repair": line.repairing = true
                case "approval": line.ask = OwnerAsk(["title":"Test"])
                case "timeout": line.clock = line.now + 2
                case "blank": line.frame = nil
                case "page": line.frame = changed
                case "driver": line.driver = TestDriver()
                default: line.crashed = true
                }
            }
            do {
                let ok = try await line.deliver(tap,id:line.ticket)
                precondition(!ok,reason)
            } catch is CancellationError { precondition(reason == "cancel") }
            precondition(line.events == 0 && line.driver!.attempts == 0 && !line.pending)
        }
        let expiring = fixture(.balanced)
        expiring.pace.received(tap,at:expiring.now)
        expiring.actionDeadline = expiring.now+0.1
        let expired = try await expiring.deliver(tap,id:expiring.ticket)
        precondition(!expired && expiring.driver!.attempts == 0)
        let partial = fixture(.balanced)
        partial.onPause = { [unowned partial] in partial.frame = changed }
        let full = try await partial.deliver(.text(String(repeating:"a",count:80)),id:partial.ticket)
        precondition(!full && partial.driver!.attempts == 1)
        let cancel = fixture(.deliberate)
        cancel.wallTime = true
        cancel.clock = nil
        cancel.pace.received(tap,at:cancel.now)
        let task = Task { try await cancel.deliver(tap,id:cancel.ticket) }
        try await Task.sleep(for:.milliseconds(30))
        task.cancel()
        do { let ok = try await task.value; precondition(!ok) } catch is CancellationError {}
        precondition(cancel.driver!.attempts == 0 && !cancel.pending)
        print("PASS pacing guards, cancelled wait, expired input, changed page mid-text, same-app stale queue and no replay")
    }
}
