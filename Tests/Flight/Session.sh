#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/mobile-dive-session.XXXXXXXX")
cp iOS/App/KeyboardLayouts.json "$work/"
trap 'rm -rf "$work"' EXIT
# Compile the actual event handler, input delivery and cursor fence with local
# stand-ins for WebRTC and the phone. No screen sharing, login or network.
{
 sed '$d' Tests/Flight/SessionChecks.swift
 sed -n '/^    func changeView(/,/^    }$/p; /^    func fence()/,/^    }$/p; /^    func say(/,/^    }$/p; /^    func answer(/,/^    }$/p; /^    private func consent(/,/^    }$/p; /^    private func parting()/,/^    }$/p; /^    private func post(/,/^    }$/p; /^    private func handle(/,/^    }$/p' iOS/App/PhoneSession.swift | sed 's/events?\.asking()/peek.asking()/'
 sed -n '/^    private func deliver(/,/^    }$/p' iOS/App/FlightLive.swift | sed 's/private func deliver/func deliver/'
 echo '}'
} > "$work/Session.swift"
{
 sed '$d' Tests/Flight/Resume.swift
 sed -n '/^    private func requireSelection(/,/^    }$/p; /^    private func tryResume(/,/^    }$/p; /^    private func approveMotion(/,/^    }$/p' iOS/App/FlightLive.swift
 echo '}'
} > "$work/Resume.swift"
{
 cat Tests/Flight/Return.swift
 echo 'private extension Probe {'
 for method in resumeTask openTask tryResume dial allow choose reply requireSelection goBack dropped connected home ready mediaReady adopt; do
   sed -n "/^    .*func $method(/,/^    }$/p" iOS/App/FlightLive.swift | sed 's/any PhoneCall/PhoneCall/g'
 done
 echo '}'
} > "$work/Return.swift"
swiftc -swift-version 5 -parse-as-library iOS/App/{ReturnPlace,LaunchName,Channel,TaskMemory,TaskHistory,ScreenPose,ScreenPatch,ControlRecovery,Brain,SessionNotices,ScreenFrame,TypingLayout,FlightPolicy,FlightOpening,FlightFault,OwnerAsk,ScreenScope,PilotAction}.swift Tests/Flight/Continuity.swift "$work/Resume.swift" "$work/Return.swift" "$work/Session.swift" -o "$work/check"
"$work/check"
swiftc -swift-version 5 -parse-as-library iOS/App/{Brain,SessionNotices}.swift Tests/Flight/Notices.swift -o "$work/notices"
"$work/notices"
{
 sed '$d' Tests/Flight/Recovery.swift
 sed -n '/^    private func ready(_ id:UUID)/,/^    private func tick(_ id:UUID)/p' iOS/App/FlightLive.swift | sed '$d'
 echo '}'
} > "$work/Recovery.swift"
swiftc -swift-version 5 -parse-as-library iOS/App/{ReturnPlace,LaunchName,Channel,TaskMemory,ControlRecovery,TypingLayout,FlightPolicy,FlightOpening,Brain,SessionNotices,ScreenPose}.swift "$work/Recovery.swift" -o "$work/recovery"
"$work/recovery"
