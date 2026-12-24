#!/bin/bash
# Lets a small app hum and taps it again and again: how many of the taps deliver nothing? Only for a machine that nobody uses, see
# the workflow "Sound". Usage: taps.sh [rounds]
set -uo pipefail
[[ -n "${CI:-}" ]] || { echo "This makes noise and answers a dialog of macOS. It runs on GitHub, see the workflow Sound." >&2; exit 1; }
here="$(cd "$(dirname "$0")" && pwd)"

bundle() { # <path> <identifier> <name>
    mkdir -p "$1/Contents/MacOS"
    plutil -create xml1 "$1/Contents/Info.plist"
    for pair in CFBundleIdentifier="$2" CFBundleName="$3" CFBundleExecutable="$3" CFBundlePackageType=APPL "NSAudioCaptureUsageDescription=To count taps."; do
        plutil -insert "${pair%%=*}" -string "${pair#*=}" "$1/Contents/Info.plist"
    done
    plutil -insert LSEnvironment -json "{\"ROUNDS\": \"${rounds}\"}" "$1/Contents/Info.plist"
    swiftc -O -swift-version 5 -o "$1/Contents/MacOS/$3" "$here/$3.swift" || exit 1
    codesign --force --sign - "$1"
}
rounds="${1:-100}"
sw_vers
swiftc -O -o /tmp/hand "$here/hand.swift" || exit 1
bundle /tmp/Tone.app com.example.tone Tone
bundle /tmp/Taps.app com.example.taps Taps
SwitchAudioSource -t output -s "BlackHole 2ch"
open /tmp/Tone.app
sleep 3
open /tmp/Taps.app
sleep 2
/tmp/hand com.apple.UserNotificationCenter click Allow || echo "macOS did not ask"
for _ in $(seq 1 $((rounds * 3 + 60))); do
    grep -q DONE /tmp/taps.txt && break
    pgrep -x Taps > /dev/null || { echo "::error::The app is gone"; break; }
    sleep 1
done
cat /tmp/taps.txt
grep -q DONE /tmp/taps.txt
