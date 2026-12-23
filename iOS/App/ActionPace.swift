import Foundation

/// One per connection. All times use system uptime. A receipt measures the
/// end of native dispatch, never whether the target app did what was intended.
struct ActionPace {
    let speed: ActionSpeed
    private var last: Double?
    private var typing = false

    init(_ speed: ActionSpeed) { self.speed = speed }

    func earliest(_ action: Gesture, tapped: Double) -> Double {
        let focus = action.types && tapped > 0 ? tapped + 0.2 : 0
        guard let last else { return focus }
        return max(focus, last + (typing && action.types ? speed.typingGap : speed.gap))
    }

    mutating func received(_ action: Gesture, at time: Double) {
        last = time
        switch action {
        case .text, .erase: typing = true
        default: typing = false
        }
    }

    /// Ordinary field edits can alter a few cells (caret, suggestions,
    /// inserted characters). Never tolerate a page-sized change during typing.
    static func compatible(_ a: [UInt8], _ b: [UInt8], for action: Gesture) -> Bool {
        guard !a.isEmpty, a.count == b.count else { return false }
        switch action {
        case .text, .erase:
            let changed = zip(a, b).lazy.filter { abs(Int($0.0) - Int($0.1)) > 10 }.count
            return changed < a.count / 20
        default: return !ScreenPatch.differs(a, b)
        }
    }

    /// FlightPolicy already bounded and validated the full text. Preserve
    /// graphemes, the original deadline and the keyboard's own stroke mapping.
    func parts(_ action: Gesture) -> [Gesture] {
        guard case let .text(text) = action else { return [action] }
        var rest = text[...], parts = [Gesture]()
        while !rest.isEmpty {
            let chunk = rest.prefix(speed.characters)
            parts.append(.text(String(chunk)))
            rest = rest[chunk.endIndex...]
        }
        return parts
    }
}

/// A fresh timestamp alone may be an animation or the old screen. Require
/// two distinct, matching observations of a changed picture, away from the
/// status bar. Only the in-memory thumbnail is retained during the wait.
struct ScreenTransition {
    let before: [UInt8]
    let issued: Double
    private var candidate = [UInt8]()
    private var since = 0.0
    private var latest = 0.0

    init(before: [UInt8], issued: Double) {
        self.before = before
        self.issued = issued
    }

    mutating func settled(_ outline: [UInt8], captured: Double) -> Bool {
        guard captured > issued, captured > latest else { return false }
        latest = captured
        guard !before.isEmpty, before.count == outline.count, ScreenPatch.differs(before, outline) else {
            candidate = []
            return false
        }
        if ScreenPatch.differs(candidate, outline) {
            candidate = outline
            since = captured
            return false
        }
        return captured - since >= 0.08
    }
}
