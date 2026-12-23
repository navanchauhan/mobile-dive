#!/usr/bin/env python3
"""Regenerate the bundled key maps with Python 3.9+ and a CLDR release-43 checkout.

    python3 Tools/keyboard-layouts.py /path/to/cldr/keyboards/osx

Then run Tools/keyboard-check.swift, which leaves out what iOS does differently.

Source: https://github.com/unicode-org/cldr/tree/release-43/keyboards/osx
Keep the release's unicode-license.txt alongside the output as Unicode-License.txt.
"""
import json
from pathlib import Path
import re
import sys
import unicodedata
import xml.etree.ElementTree as ET


# Physical ISO positions to USB keyboard usages. Bits 8 and 9 add Shift and Option.
ROWS = {
    "E": [0x35, *range(0x1E, 0x28), 0x2D, 0x2E, 0x89],
    "D": [None, 20, 26, 8, 21, 23, 28, 24, 12, 18, 19, 0x2F, 0x30, 0x31],
    "C": [None, 4, 22, 7, 9, 10, 11, 13, 14, 15, 0x33, 0x34],
    "B": [0x64, 29, 27, 6, 25, 5, 17, 16, 0x36, 0x37, 0x38, 0x87],
    "A": [None, None, None, 0x2C],
}
NAMES = {
    "Turkish-QWERTY-PC": "Turkish Q (PC)", "Turkish-QWERTY": "Turkish Q (Legacy)",
    "Turkish": "Turkish F", "U.S.": "US", "USInternational-PC": "US International (PC)",
    "RussianWin": "Russian (PC)", "TibetanOtaniUS": "Tibetan Otani US",
    "Byelorussian": "Belarusian", "DVORAK - QWERTY CMD": "Dvorak (QWERTY Command)",
}


def unescape(text):
    return re.sub(r"\\u\{([0-9A-Fa-f]+)\}", lambda m: chr(int(m[1], 16)), text)


def layers(root, caps):
    for group in root.findall("keyMap"):
        for combination in group.get("modifiers", "").split(" "):
            # Leave optional modifiers off. Never synthesize Command, Control or Caps Lock.
            parts = combination.split("+")
            if ("caps" in parts and not caps) or (caps and not {"caps", "caps?"}.intersection(parts)):
                continue
            required = {m.removesuffix("L") for m in parts if m and m != "caps" and not m.endswith("?")}
            if required <= {"shift", "opt"}:
                yield (0x100 if "shift" in required else 0) | (0x200 if "opt" in required else 0), group


def layout(path):
    root = ET.parse(path)
    name = root.find("names/name").get("value")
    name = NAMES.get(name, " ".join(name.replace("Sami", " Sami").replace("-", " ").replace("_", " ").split()))
    # CLDR gives the unmodified Latin keys of these layouts their native script only with Caps Lock on.
    caps = path.stem.startswith(("chr-", "iu-"))
    if caps:
        name += " (Caps Lock on)"
    rules = [(unescape(t.get("from")), unescape(t.get("to", ""))) for t in root.iter("transform")]
    dead = {source[:-1] for source, _ in rules if source.endswith(" ")}
    keys, transforms = {}, {}

    def add(text, strokes):
        text = unicodedata.normalize("NFC", text)
        if len(text) == 1 and not unicodedata.category(text).startswith("C"):
            keys.setdefault(text, strokes)

    # Prefer ordinary keys to combinations. A dead key by itself emits nothing.
    for modifier, group in sorted(layers(root, caps), key=lambda layer: layer[0]):
        for key in group.findall("map"):
            iso = key.get("iso")
            code = ROWS[iso[0]][int(iso[1:])] | modifier
            text = unescape(key.get("to"))
            if path.stem == "tr-t-k0-osx-qwerty-var" and code == 0x217:
                text = "₺"  # Option-T on newer Turkish Q keyboards.
            if key.get("transform") != "no":
                transforms.setdefault(text, code)
                if text in dead:
                    continue
            add(text, [code])

    # Include two-key compositions and the space that commits a literal accent.
    # A key may emit several scalars, e.g. a Vietnamese tone mark.
    for source, result in rules:
        for i in range(1, len(source)):
            first, second = source[:i], source[i:]
            if first in transforms and second in transforms:
                add(result, [transforms[first], transforms[second]])
                break
    return {"id": path.stem, "name": name, "keys": keys}


def main(directory):
    layouts = {}
    for path in sorted(directory.glob("*-t-k0-osx*.xml")):
        entry = layout(path)
        # Belgian appears under German, Dutch and French.
        if layouts.setdefault(entry["name"], entry)["keys"] != entry["keys"]:
            raise ValueError(f"Different layouts named {entry['name']}")
    if len(layouts) != 134:
        raise ValueError("Expected the complete CLDR release-43 OS X keyboard directory")
    output = Path(__file__).resolve().parents[1] / "iOS/App/KeyboardLayouts.json"
    lines = [json.dumps(layouts[name], ensure_ascii=False, separators=(",", ":")) for name in sorted(layouts)]
    output.write_text("[\n" + ",\n".join(lines) + "\n]\n", encoding="utf-8")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
