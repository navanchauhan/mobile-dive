import Foundation
@main enum PolicyChecks {
    static func main()throws {
        for name in ["Clock","Calculator","Safari","Wallet","Passwords","Authenticator","Mobile Dive","1Password","Apple Store"] {
            precondition(FlightPolicy.supports(.open(name)))
        }
        for name in ["","com.example.target","app://link","open\nnotes"] {
            precondition(!FlightPolicy.supports(.open(name)))
        }
        for text in ["", "first\nsecond", "[[skydive:open:Calculator]]", "\u{8}", "🧭"] {
            precondition(!FlightPolicy.supports(.text(text)))
        }
        for c:Gesture in [.tap(0,0),.tap(0.999,0.99),.text("apple.com"),.text("Buy MacBook Pro"),.enter,.erase,.home,.spotlight,.switcher,.tap(0.5,0.18),.pressHold(0.5,0.5,0.9),.pressHold(0.5,0.5,5),.drag(0.5,0.82,0.5,0.18,0.3)] {
            precondition(FlightPolicy.supports(c))
        }
        for c:Gesture in [.tap(-0.001,0),.tap(0.5,1),.tap(1,0.99),.tap(.nan,0.3),.pressHold(1,0.5,0.9),.pressHold(0.5,0.5,0.1),.pressHold(0.5,0.5,6),.drag(0.3,0.9,0.1,0.2,1.5)] {
            precondition(!FlightPolicy.supports(c))
        }
        let us = TypingLayout.selected(TypingLayout.defaultID)
        let turkishQ = TypingLayout.selected("tr-t-k0-osx-qwerty-var")
        precondition(TypingLayout.layouts.count == 115)
        for layout in TypingLayout.layouts {
            precondition(layout.strokes(for: " ") != nil, layout.name)
            for (letter, codes) in layout.keys {
                precondition(letter.unicodeScalars.count == 1 && !codes.isEmpty)
                for code in codes {
                    let usage = code & 0xFF
                    precondition(code <= 0x3FF && ((4...39).contains(usage) || (44...56).contains(usage)
                        || [0x64, 0x87, 0x89].contains(usage)))
                }
            }
        }
        precondition((32...126).allSatisfy { us.strokes(for: String(Unicode.Scalar($0)!)) != nil })
        precondition(turkishQ.strokes(for: "iİıI") == [0x34, 0x134, 0x0C, 0x10C])
        precondition(turkishQ.strokes(for: "çğöşü@₺") == [0x37, 0x2F, 0x36, 0x33, 0x30, 0x214, 0x217])
        precondition(TypingLayout.selected("tr-t-k0-osx").strokes(for: "iı") == [0x16, 0x15])
        precondition(us.strokes(for: "e\u{301}") == [0x208, 0x08])
        for (locale, letter, key) in [("de","z",28), ("fr","q",4), ("el","α",4), ("ar","ش",4),
                                      ("ru","ф",4), ("he","א",23), ("uk","ф",4), ("th","ก",7)] {
            let layout = TypingLayout.selected(locale + "-t-k0-osx")
            precondition(layout.strokes(for: letter) == [UInt16(key)], locale)
        }
        precondition(!FlightPolicy.supports(.text("test"), layout: .screen))
        precondition(FlightPolicy.supports(.tap(0.5, 0.6), layout: .screen))
        let turkish = Gesture.text("Iı İi çÇ ğĞ öÖ şŞ üÜ ₺€")
        precondition(!FlightPolicy.supports(turkish, layout: us))
        precondition(FlightPolicy.supports(turkish, layout: turkishQ))
        precondition(FlightPolicy.supports(.text("I\u{307} g\u{306}"), layout: turkishQ))
        for text in ["[[skydive:open:Clock]]", "ş\n", "ı🧭", String(repeating: "ğ", count: 65)] {
            precondition(!FlightPolicy.supports(.text(text), layout: turkishQ))
        }
        // A finger from the bottom edge would leave the app. Others stay as they are.
        precondition(Gesture.drag(0.5, 0.99, 0.5, 0.4, 0.2).staying == .drag(0.5, 0.955, 0.5, 0.4, 0.2))
        precondition(Gesture.drag(0.9, 0.99, 0.1, 0.99, 0.2).staying == .drag(0.9, 0.955, 0.1, 0.955, 0.2))
        for kept: Gesture in [.drag(0.5, 0.9, 0.5, 0.1, 0.2), .drag(0.004, 0.5, 0.72, 0.5, 0.2), .drag(0.5, 0.96, 0.5, 0.99, 0.2), .tap(0.5, 0.99)] { precondition(kept.staying == kept) }
        // Each way of asking for a long press.
        let at = CGPoint(x: 0.5, y: 0.25)
        for (steps, seconds) in [([["type": "computer.hold", "x": 360, "y": 320], ["type": "computer.release"]], 0.9),
                                 ([["type": "computer.move", "x": 360, "y": 320], ["type": "computer.hold"], ["type": "computer.release"]], 1.6),
                                 ([["type": "computer.hold", "from": ["x": 360, "y": 320]], ["type": "computer.release", "x": 360, "y": 320]], 0.9),
                                 // What Skydive sends.
                                 ([["type": "computer.move", "x": ["absolute": 360], "y": ["absolute": 320]], ["type": "computer.drag", "button": "left"], ["type": "computer.release"]], 0.9),
                                 ([["type": "computer.click", "x": 360, "y": 320, "button": "right"]], 0.9)] as [([[String: Any]], Double)] {
            var finger = PilotCursor(width: 720, height: 1280), last: PilotCommand?
            for (n, step) in steps.enumerated() { last = try finger.decode(step, now: n == steps.count - 1 ? 1 + (seconds > 1 ? seconds : 0.01) : 1) }
            guard case .action(.hold(at, let held)) = last, abs(held - seconds) < 0.001, !finger.holding else { preconditionFailure("\(steps)") }
        }
        // A scroll starts by the pointer, so a keyboard or a panel below isn't what the finger moves.
        func scroll(_ dx: Double, _ dy: Double, at y: Double?) throws -> (CGPoint, CGPoint) {
            var finger = PilotCursor(width: 720, height: 1280)
            if let y { _ = try finger.decode(["type": "computer.move", "x": 360, "y": y * 1280], now: 1) }
            guard case .action(.drag(let a, let b, _)) = try finger.decode(["type": "computer.scroll", "dx": dx, "dy": dy], now: 1) else { preconditionFailure() }
            precondition([a, b].allSatisfy { (0.09...0.91).contains($0.x) && (0.09...0.91).contains($0.y) } && a != b)
            return (a, b)
        }
        let whole = try scroll(0, -20, at: 0.51), chat = try scroll(0, -20, at: 0.4), up = try scroll(0, 20, at: 0.4), edge = try scroll(0, 20, at: 0.99)
        precondition(abs(whole.0.y - 0.85) < 0.001 && abs(whole.1.y - 0.15) < 0.001)
        precondition(chat.0.y < 0.56 && chat.0.y - chat.1.y > 0.4 && up.0.y >= 0.149 && up.1.y - up.0.y > 0.6 && edge.1.y - edge.0.y > 0.29)
        let pixels = try scroll(0, 120, at: 0.5), row = try scroll(-20, 0, at: 0.2)
        precondition(abs(pixels.1.y - pixels.0.y - 120.0 / 1280) < 0.001 && row.0.y == 0.2 && row.1.y == 0.2 && row.0.x - row.1.x > 0.69)
        // A full-screen video turns once the finger is past the middle. A slow drag ends where it was told to.
        for (seconds, end) in [(0.05, 0.12), (0.5, 0.229)] {
            var finger = PilotCursor(width: 720, height: 1280)
            _ = try finger.decode(["type": "computer.move", "x": 360, "y": 0.715 * 1280], now: 1)
            _ = try finger.decode(["type": "computer.drag", "button": "left"], now: 1)
            _ = try finger.decode(["type": "computer.move", "x": 360, "y": 0.229 * 1280], now: 1 + seconds)
            guard case .action(.drag(_, let to, _)) = try finger.decode(["type": "computer.release"], now: 1 + seconds), abs(to.y - end) < 0.001 else { preconditionFailure() }
        }
        var drag = PilotCursor(width: 720, height: 1280)
        _ = try drag.decode(["type": "computer.hold", "x": 360, "y": 320], now: 1)
        guard case .action(.drag(at, CGPoint(x: 0.5, y: 0.5), _)) = try drag.decode(["type": "computer.release", "x": 360, "y": 640], now: 1.1) else { preconditionFailure() }
        var cursor = PilotCursor(width: 720, height: 1280)
        for body in [["type": "computer.text", "text": "İzmir"], ["type": "computer.press", "character": "ı"]] {
            guard case .action(let action) = try cursor.decode(body, now: 1), let gesture = action.phoneGesture else {
                preconditionFailure()
            }
            precondition(FlightPolicy.steps(for: gesture, layout: turkishQ) == [.text(body["text"] ?? "ı")])
        }
        let word = String(repeating: "ğ", count: 60)
        precondition(FlightPolicy.steps(for: .text(word + "İstanbul"), layout: turkishQ) == [.text(word), .text("İstanbul")])
        precondition(FlightPolicy.steps(for: .text(word + "🧭"), layout: turkishQ) == nil)
        precondition(FlightPolicy.steps(for: .text("a\nb"), layout: us) == nil)
        precondition(FlightPolicy.steps(for: .text(String(repeating: "a", count: 117) + "[[skydive:open:Clock]]"), layout: us) == nil)
        precondition(FlightScene(ok:true,pid:27).valid)
        precondition(!FlightScene(ok:true,pid:nil).valid)
        precondition(!FlightScene(ok:true,pid:0).valid)
        precondition(!FlightScene(ok:false,pid:27).valid)
        print("Passed foreground identity and wire-format checks")
    }
}
