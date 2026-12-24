#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/mobile-dive-eval.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -parse-as-library iOS/App/Eval{Trace,Live,Storage,Upload,Session}.swift \
    Tests/Flight/EvalChecks.swift -o "$work/eval"
"$work/eval" "$work"
