#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/mobile-dive-eval.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -parse-as-library iOS/App/Eval{Trace,Live,Skydive,Export,Storage,Upload,Session}.swift \
    Tools/EvalReplay.swift Tests/Flight/EvalChecks.swift -o "$work/eval"
"$work/eval" "$work"
# The build for outside testers must hold no trace of the receiver.
swiftc -swift-version 5 -parse-as-library -D DIVE_PUBLIC -emit-library iOS/App/Eval{Trace,Live,Skydive,Export,Storage,Upload,Session}.swift \
    -o "$work/public.dylib"
if grep -aq darkfactory "$work/public.dylib"; then echo 'FAIL receiver in public build' >&2; exit 1; fi
echo 'PASS public build has no receiver'
