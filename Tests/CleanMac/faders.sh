#!/bin/bash
# Turns a humming app down again and again, and listens. Once a quieter app fell silent on a clean Mac, right after the permission had
# been given. Ricasso makes a tap that delivers nothing anew, and writes it down: this counts those lines too.
#
# Only for a machine that nobody uses, see the workflow "Sound". Usage: faders.sh [rounds]
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/tools.sh"

make_tone
SwitchAudioSource -t output -s "BlackHole 2ch" > /dev/null
open /Applications/Tone.app
sleep 4
loud=$(level)
half() { is_between "$1" "$(awk -v l="$loud" 'BEGIN { print l * 0.2 }')" "$(awk -v l="$loud" 'BEGIN { print l * 0.3 }')"; }
began=$(date "+%Y-%m-%d %H:%M:%S")
good=0

for round in $(seq 1 "${1:-20}"); do
    # Everything as it was then: a fresh start, and the question about the permission.
    osascript -e 'quit app "Ricasso"' 2> /dev/null
    sleep 2
    tccutil reset AudioCapture com.sergeyaik.ricasso > /dev/null
    open /Applications/Ricasso.app
    sleep 4
    /tmp/hand com.sergeyaik.ricasso has Tone > /dev/null || hand icon
    hand set Tone 0.5
    sleep 1
    hand click Allow
    sleep 1.5
    /tmp/hand com.apple.UserNotificationCenter click Allow || wrong "macOS did not ask"
    sleep 2
    /tmp/hand com.sergeyaik.ricasso has Tone > /dev/null || hand icon
    told="round $round:"
    for _ in 1 2 3; do
        hand set Tone 0.5
        sleep 1.5
        now=$(level 0.5)
        told+=" $now"
        if half "$now"; then good=$((good + 1)); else wrong "round $round: $now instead of a quarter of $loud"; fi
        hand set Tone 1
        sleep 2.5
    done
    echo "$told"
done

echo "=== What the app has written down"
log show --start "$began" --info --predicate 'subsystem == "com.sergeyaik.ricasso" AND eventMessage BEGINSWITH "sound"' > /tmp/sound.txt
grep -E "nothing came through|: .*: " /tmp/sound.txt | grep -v "goes through Ricasso" | cut -c1-300
echo "=== $good times a quarter was left, $problems times something else. Taps that delivered nothing and were made anew: $(grep -c "nothing came through" /tmp/sound.txt)"
exit $((problems > 0))
