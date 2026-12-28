#!/bin/bash
# Two screens, folds and turns, on pictures drawn here. No phone or network.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/flight-screens.XXXXXXXX")
trap 'rm -r "$work"' EXIT
cp iOS/App/KeyboardLayouts.json "$work/"
{
 echo 'import ImageIO'
 sed -n '/^struct PilotInstructions {/,/^}$/p' iOS/App/PhoneSession.swift
 sed -n '/^enum CaptureStep:/,/^}$/p' iOS/App/Capture.swift
 sed '$d' Tests/Flight/Voice.swift
 sed -n '/^    func prepareControlPlayback(.*-> Bool {$/,/^    }$/p; /^    private func configureAudio(/,/^    }$/p' iOS/App/Capture.swift
 echo '}'
 sed '$d' Tests/Flight/Screens.swift
 sed -n '/^    private static func streamDiagnostic(/,/^    }$/p; /^    private struct Shape {/,/^    }$/p; /^    private func screen(/,/^    }$/p' iOS/App/Capture.swift | sed 's/^    private /    /'
 echo '}'
} > "$work/Screens.swift"
swiftc -swift-version 5 -parse-as-library iOS/App/{LaunchName,TypingLayout,Channel,FlightPolicy,PhoneMove,ScreenFrame,ScreenPose,SkydiveRenderer,PilotAction}.swift "$work/Screens.swift" -o "$work/check"
"$work/check"
bash Tests/Flight/Motion.sh
