#!/bin/bash
# Run after Tools/prepare.sh. Opens sockets only on this computer's loopback
# address. No phone, pairing or developer service is involved.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
temp="$(mktemp -d "${TMPDIR:-/tmp}/flight-reach.XXXXXXXX")"
trap 'rm -rf "$temp"' EXIT
engine="${FLIGHT_TEST_ENGINE:-$PWD/build/TestFlight/engine}"
cp -R "$engine" "$temp/engine"
pkg="$temp/engine/RoamRun/RoamRunDevice"
cp iOS/Vendor/Context/DiveFlight.lock "$pkg/Cargo.lock"
cat iOS/Native/Reach.rs Tests/Flight/NativeReach.rs > "$pkg/src/Reach.rs"
cat iOS/Native/Screen.rs Tests/Flight/NativeScreen.rs > "$pkg/src/Screen.rs"
cat Tests/Flight/NativeHold.rs >> "$pkg/src/lib.rs"
grep -q 'mod flight_reach;' "$pkg/src/lib.rs"
grep -q 'mod flight_screen;' "$pkg/src/lib.rs"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/build/NativeImageChecks}"
cd "$pkg"
cargo test --lib --locked --offline -- flight_reach::reach_tests flight_screen::screen_tests \
    stationary_long_press_lifts_at_the_same_point a_pinch_spreads_two_fingers_about_its_centre a_touch_told_to_stop_lifts_only_what_is_down \
    fingers_cut_off_are_all_lifted_at_once layout_input_only_accepts_printable_keys_and_releases_modifiers \
    a_text_is_typed_stroke_by_stroke_at_the_devices_pace an_input_gets_the_time_its_length_needs
