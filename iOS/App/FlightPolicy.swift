import Foundation

/// Only the foreground PID crosses the native session boundary.
struct FlightScene:Decodable, Sendable {
    let ok:Bool
    var pid:Int32?
    var reason:String?
    var valid:Bool {ok && (pid ?? 0)>0}
}

/// Wire format and device input capabilities. No content-based rules.
enum FlightPolicy {
    static func steps(for input: Gesture, layout: TypingLayout = .current) -> [Gesture]? {
        if case .text(let text) = input {
            guard !text.isEmpty else { return nil }
            return textSteps(text, layout: layout, allowReturn: false)
        }
        return input.valid ? [input] : nil
    }

    /// Check the full command before delivery. Only type_text uses line breaks as Return.
    static func textSteps(_ text: String, layout: TypingLayout, allowReturn: Bool) -> [Gesture]? {
        let plain = text.precomposedStringWithCanonicalMapping
        guard plain.utf8.count <= (allowReturn ? 4000 : 4096), !LaunchName.reserved(plain) else { return nil }
        var chunk = "", steps = [Gesture]()
        func flush() {
            if !chunk.isEmpty { steps.append(.text(chunk)); chunk = "" }
        }
        for character in plain {
            if character == "\n" {
                guard allowReturn else { return nil }
                flush()
                steps.append(.enter)
            } else {
                if chunk.utf8.count + character.utf8.count > 120 { flush() }
                chunk.append(character)
            }
        }
        flush()
        guard steps.allSatisfy({ FlightPolicy.supports($0, layout: layout) }) else { return nil }
        return steps
    }

    static func supports(_ input:Gesture)->Bool {
        supports(input, layout: .current)
    }
    static func supports(_ input: Gesture, layout: TypingLayout) -> Bool {
        guard input.valid else {return false}
        switch input {
        case .text(let text):return layout.strokes(for: text) != nil
        case .open(let name):return LaunchName.valid(name)
        default:return true
        }
    }
}
