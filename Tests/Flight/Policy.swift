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
        for c:Gesture in [.tap(0,0),.tap(0.999,0.99),.text("apple.com"),.text("Buy MacBook Pro"),.enter,.erase,.home,.spotlight,.switcher,.tap(0.5,0.18),.drag(0.5,0.82,0.5,0.18,0.3)] {
            precondition(FlightPolicy.supports(c))
        }
        for c:Gesture in [.tap(-0.001,0),.tap(0.5,1),.tap(1,0.99),.tap(.nan,0.3),.drag(0.3,0.9,0.1,0.2,1.5)] {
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
