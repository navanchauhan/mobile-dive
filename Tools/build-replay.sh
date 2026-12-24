#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/MacReplay
swiftc -O -parse-as-library iOS/App/Eval{Trace,Live,Skydive,Export}.swift Tools/{EvalReplay,DiveReplay}.swift \
    -o build/MacReplay/dive-replay
