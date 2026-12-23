// Compares the bundled key maps with the layout files in iOS and leaves out every
// key they disagree on. A layout that disagrees on more than a tenth goes.
//
//     swiftc -O Tools/keyboard-check.swift -o /tmp/keyboard-check
//     /tmp/keyboard-check "<iOS simulator runtime>/Contents/Resources/RuntimeRoot"
//
// Run it after keyboard-layouts.py, from the repository root. It only reads Apple's files.
import Carbon
import Foundation

struct Layout: Codable { let id: String, name: String; var keys: [String: [UInt16]] }

let file = URL(fileURLWithPath: "iOS/App/KeyboardLayouts.json")
let layouts = try! JSONDecoder().decode([Layout].self, from: Data(contentsOf: file))
let folder = CommandLine.arguments[1] + "/System/Library/KeyboardLayouts/USBKeyboardLayouts.bundle/uchrs/"
let aliases = ["Belarusian": "Byelorussian", "Russian (PC)": "RussianWin", "Turkish F": "Turkish", "Turkish Q (PC)": "TurkishQWERTYPC",
               "Turkish Q (Legacy)": "TurkishQWERTY", "Dvorak (QWERTY Command)": "DvorakQWERTY", "Arabic North Africa": "ArabicNorth_Africa"]

func apple(_ name: String) -> Data? {
    let plain = name.replacingOccurrences(of: " (Caps Lock on)", with: "")
    let stem = aliases[plain] ?? plain.filter { $0.isLetter || $0.isNumber }
    let files = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
    guard let match = files.first(where: { $0.lowercased() == stem.lowercased() + ".uchr" }) else { return nil }
    return try? Data(contentsOf: URL(fileURLWithPath: folder + match))
}
/// What iOS makes of these strokes. Its files are indexed by USB keyboard usage.
func typed(_ strokes: [UInt16], _ data: Data, caps: Bool) -> String {
    data.withUnsafeBytes { raw in
        let table = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress!
        var dead: UInt32 = 0, text = ""
        for stroke in strokes {
            var modifiers: UInt32 = caps ? UInt32(alphaLock >> 8) : 0
            if stroke & 0x100 != 0 { modifiers |= UInt32(shiftKey >> 8) }
            if stroke & 0x200 != 0 { modifiers |= UInt32(optionKey >> 8) }
            var units = [UniChar](repeating: 0, count: 8), count = 0
            UCKeyTranslate(table, stroke & 0xFF, UInt16(kUCKeyActionDown), modifiers, 40, 0, &dead, 8, &count, &units)
            text += String(utf16CodeUnits: units, count: count)
        }
        return text.precomposedStringWithCanonicalMapping
    }
}

var checked = [Layout]()
for var layout in layouts {
    guard let data = apple(layout.name) else { print("Left out \(layout.name): not in iOS"); continue }
    let caps = layout.name.hasSuffix("(Caps Lock on)"), all = layout.keys
    let missing = all.filter { letter, strokes in
        let result = typed(strokes, data, caps: caps)
        if result == letter { return false }
        // Some keys show nothing until the next letter. Look at both together.
        return !result.isEmpty || !all.contains { typed($1, data, caps: caps) == $0 && typed(strokes + $1, data, caps: caps) == (letter + $0).precomposedStringWithCanonicalMapping }
    }
    if missing.count * 10 > all.count { print("Left out \(layout.name): \(missing.count) of \(all.count) differ"); continue }
    if !missing.isEmpty { print("\(layout.name) without \(missing.keys.sorted().joined(separator: " "))") }
    layout.keys = all.filter { missing[$0.key] == nil }
    checked.append(layout)
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
let lines = try! checked.map { String(decoding: try encoder.encode($0), as: UTF8.self) }
try! Data(("[\n" + lines.joined(separator: ",\n") + "\n]\n").utf8).write(to: file)
print("Kept \(checked.count) of \(layouts.count)")
