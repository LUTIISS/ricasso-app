#!/bin/bash
# Uses the app on a clean Mac the way people do: clicks, copies, turns a sound down and listens, wakes a frozen app, removes
# another one and puts it back. It takes a picture of every step.
#
# Only for a machine that nobody uses, see .github/actions/clean-mac. Usage: walk.sh <folder for the pictures>
set -uo pipefail
[[ -n "${CI:-}" ]] || { echo "This takes over the pointer, the keyboard, the clipboard and the sound. It runs on GitHub, see .github/actions/clean-mac." >&2; exit 1; }
here="$(cd "$(dirname "$0")" && pwd)"
out="${1:?the folder for the pictures}"
mkdir -p "$out"
problems=0

fine() { echo "fine: $1"; }
wrong() { echo "::error::$1"; problems=$((problems + 1)); }
look() {
    sleep "${2:-1.5}"
    screencapture -x "$out/$1.png"
    pgrep -x Ricasso > /dev/null || wrong "The app is gone at: $1"
}
hand() { /tmp/hand com.sergeyaik.ricasso "$@" || wrong "Could not: $*"; }
reads() { if /tmp/hand com.sergeyaik.ricasso has "$1" > /dev/null; then fine "it says: $1"; else wrong "It does not say: $1"; fi; }
keys() { osascript -e "tell application \"System Events\" to keystroke \"$1\" using {$2}" || wrong "Could not press $1"; }
key() { osascript -e "tell application \"System Events\" to key code $1" || wrong "Could not press the key $1"; }
in_front() { osascript -e 'tell application "System Events" to name of first process whose frontmost is true'; }

swiftc -O -o /tmp/hand "$here/hand.swift" || exit 1

echo "=== The first start"
open /Applications/Ricasso.app
look 01-first-start 8
reads "Quiet for now"
reads "Open Ricasso at login?"

printf 'Copied before the first look at the history' | pbcopy
sleep 1.5
screencapture -x -c -R 0,0,480,300
look 02-copies-on-the-panel
hand click "More: Microphone"
look 03-list
key 53

echo "=== The window"
hand click window
look 04-window 3
[[ "$(in_front)" == Ricasso ]] && fine "the window is in front" || wrong "In front is $(in_front) and not the window"
for page in 2-load 3-battery 4-apps 5-settings; do
    keys "${page%%-*}" "command down"
    look "05-page-$page" 3
done
keys w "command down"
sleep 1
/tmp/hand com.sergeyaik.ricasso has settings > /dev/null && wrong "The window does not close"
[[ "$(in_front)" != Ricasso ]] && fine "after the window the app before it is in front: $(in_front)" || wrong "Ricasso stays in front without a window"

echo "=== The history"
keys v "control down, command down"
look 06-history 2
reads "Search the clipboard"
key 36
look 07-paste-needs-a-permission 1
keys m "control down, command down"
look 08-microphone-muted 1
keys m "control down, command down"

echo "=== Pasting"
# What a person does in System Settings. These machines let a script write it down.
sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier, flags, last_modified) VALUES ('kTCCServiceAccessibility', 'com.sergeyaik.ricasso', 0, 2, 4, 1, 'UNUSED', 0, $(date +%s));"
pkill universalAccessAuthWarn
osascript -e 'quit app "Ricasso"'
sleep 3
open /Applications/Ricasso.app
echo "A note:" > /tmp/note.txt
open -a TextEdit /tmp/note.txt
sleep 5
keys v "control down, command down"
sleep 1
osascript -e 'tell application "System Events" to keystroke "copied"'
look 09-search 1
key 36
sleep 1.5
if /tmp/hand com.apple.TextEdit has "Copied before the first look at the history" > /dev/null; then fine "Enter pastes into the app where one works"; else wrong "Nothing was pasted"; fi
look 09-pasted 0
if /tmp/hand com.sergeyaik.ricasso letgo; then fine "no key is left pressed after pasting"; else wrong "Command is still pressed after pasting"; fi
pkill TextEdit

echo "=== The sound"
if system_profiler SPAudioDataType | grep -q "BlackHole 2ch"; then
    SwitchAudioSource -t output -s "BlackHole 2ch" > /dev/null
    # level [seconds] [what]: how loud it is. While macOS waits for an answer about the microphone, the device stands still.
    level() {
        sox -q -t coreaudio "BlackHole 2ch" -n trim 0 "${1:-1.5}" stat > /tmp/level.txt 2>&1 &
        local pid=$!
        for _ in $(seq 1 60); do jobs -r -p | grep -q "^$pid$" || break; sleep 0.2; done
        if jobs -r -p | grep -q "^$pid$"; then kill -9 $pid; echo stuck; return; fi
        awk -v what="${2:-RMS     amplitude}" 'index($0, what) == 1 { print $NF }' /tmp/level.txt
    }
    between() { if awk -v v="$2" -v a="$3" -v b="$4" 'BEGIN { exit !(v ~ /^-?[0-9.]+$/ && v + 0 >= a && v + 0 <= b) }'; then fine "$1: $2"; else wrong "$1: $2 instead of $3 to $4"; fi; }

    app=/Applications/Tone.app/Contents
    mkdir -p "$app/MacOS"
    plutil -create xml1 "$app/Info.plist"
    for pair in CFBundleIdentifier=com.example.tone CFBundleName=Tone CFBundleExecutable=Tone CFBundlePackageType=APPL CFBundleShortVersionString=1.0; do
        plutil -insert "${pair%%=*}" -string "${pair#*=}" "$app/Info.plist"
    done
    swiftc -O -o "$app/MacOS/Tone" "$here/Tone.swift" && codesign --force --sign - /Applications/Tone.app
    open /Applications/Tone.app
    sleep 4
    loud=$(level)
    between "the app hums" "$loud" 0.2 0.5
    share() { awk -v l="$loud" -v s="$1" 'BEGIN { print l * s }'; }

    hand icon
    look 10-tone-on-the-panel 2
    reads Tone
    hand set Tone 0.5
    look 11-sound-needs-a-permission 1.5
    hand click Allow
    look 12-macos-asks 2
    /tmp/hand com.apple.UserNotificationCenter click Allow || wrong "macOS did not ask"
    sleep 2
    /tmp/hand com.sergeyaik.ricasso has Tone > /dev/null || hand icon
    hand set Tone 0.5
    sleep 1.5
    look 13-tone-at-half
    between "at half of the fader a quarter is left" "$(level)" "$(share 0.2)" "$(share 0.3)"
    hand set Tone 0.1
    sleep 1
    between "at a tenth a hundredth" "$(level)" "$(share 0.009)" "$(share 0.011)"
    hand set Tone 0
    sleep 1
    look 14-tone-at-zero
    between "at zero nothing" "$(level 3 'Maximum amplitude')" -0.0001 0.0001
    hand set Tone 1
    sleep 2
    between "at the top everything" "$(level)" "$(share 0.95)" "$(share 1.05)"
    hand click "Mute Tone"
    sleep 1.5
    between "muted by its icon nothing" "$(level 3 'Maximum amplitude')" -0.0001 0.0001

    # A muted app that falls quiet gives its tap back, and the next sound has to be caught from its first moment.
    touch /tmp/tone-rests
    sleep 27
    if pmset -g assertions | grep -q "com.sergeyaik.ricasso"; then wrong "A muted app that is quiet keeps the Mac awake"; else fine "a muted app that is quiet lets the Mac sleep"; fi
    (sleep 1.5; rm /tmp/tone-rests) &
    between "a muted app that starts again stays silent" "$(level 5 'Maximum amplitude')" -0.0001 0.0001
    hand click "Mute Tone"
    sleep 2
    between "and comes back when it may" "$(level)" "$(share 0.95)" "$(share 1.05)"

    # The volume is remembered.
    hand set Tone 0
    sleep 1
    osascript -e 'quit app "Ricasso"'
    sleep 3
    between "without Ricasso the app is loud again" "$(level)" "$(share 0.95)" "$(share 1.05)"
    open /Applications/Ricasso.app
    sleep 6
    between "and with it silent, as it was left" "$(level 3 'Maximum amplitude')" -0.0001 0.0001
    hand icon
    hand set Tone 1
    sleep 1

    echo "=== A frozen app"
    kill -STOP "$(pgrep -x Tone)"
    key 53
    sleep 2
    hand icon
    look 20-frozen 2
    hand click "Wake the frozen apps"
    sleep 2
    look 21-woken
    [[ "$(ps -o state= -p "$(pgrep -x Tone)")" != T* ]] && fine "the frozen app is awake" || wrong "The frozen app sleeps on"

    echo "=== Removing an app"
    defaults write com.example.tone something 1
    mkdir -p ~/Library/Caches/com.example.tone ~/Library/"Application Support"/com.example.tone
    head -c 300000 /dev/urandom > ~/Library/Caches/com.example.tone/a
    head -c 200000 /dev/urandom > ~/Library/"Application Support"/com.example.tone/b
    hand click window
    sleep 2
    keys 4 "command down"
    sleep 6
    hand click "Search apps"
    osascript -e 'tell application "System Events" to keystroke "Tone"'
    sleep 1
    hand click Tone
    look 30-what-goes 4
    hand click "Quit and move to Trash*"
    look 31-gone 6
    places=(/Applications/Tone.app ~/Library/Caches/com.example.tone ~/Library/"Application Support"/com.example.tone ~/Library/Preferences/com.example.tone.plist)
    for place in "${places[@]}"; do [[ -e "$place" ]] && wrong "Still there: $place" || fine "gone: $place"; done
    pgrep -x Tone > /dev/null && wrong "The removed app still runs"
    hand click "Put back"
    look 32-back 4
    for place in "${places[@]}"; do [[ -e "$place" ]] && fine "back: $place" || wrong "Not back: $place"; done
    keys w "command down"
else
    wrong "There is no BlackHole to listen with"
fi

echo "=== Opening at login"
app=/Applications/Ricasso.app
at_login() { sudo sfltool dumpbtm 2> /dev/null | grep -A 8 "Name: Ricasso" | grep -q "Disposition: \[enabled"; }
/tmp/hand com.sergeyaik.ricasso has "Open Ricasso at login?" > /dev/null || hand icon
hand click Open
sleep 3
at_login && fine "it opens at login from now on" || { wrong "It does not open at login"; sudo sfltool dumpbtm | grep -B 2 -A 12 Ricasso; }

shelf=~/Library/"Application Support"/Ricasso/Update
number() { plutil -extract CFBundleShortVersionString raw "$1/Contents/Info.plist" 2> /dev/null; }
runs() { pgrep -x Ricasso > /dev/null; }
leave() { osascript -e 'quit app "Ricasso"'; for _ in $(seq 1 20); do runs || return; sleep 0.5; done; wrong "The app does not quit"; }
until_true() { for _ in $(seq 1 "$1"); do if eval "$2"; then return 0; fi; sleep 1; done; return 1; }
# The way macOS marks what a browser has saved: 0181 as it comes, 01c1 once a person has let it through.
mark() { xattr -w com.apple.quarantine "$1;$(printf %x "$(date +%s)");Safari;" "$app"; }
be_old() {
    leave
    mv "$app" "$(mktemp -d)/"
    unzip -q Ricasso-old.zip -d /Applications
    defaults delete com.sergeyaik.ricasso lookedForUpdate 2> /dev/null
    [[ "$(number "$app")" == 0.0.1 ]] || wrong "The old app is not in place"
}
# The old one goes on for a moment after the exchange, so the process has to be another one.
is_new() { [[ "$(number "$app")" == "$latest" ]] && runs && [[ "$(pgrep -x Ricasso)" != "$before" ]]; }
keeps_awake() { pmset -g assertions | grep -q "pid $(pgrep -x Ricasso)(Ricasso)"; }
last_start() { log show --last 2m --info --predicate 'subsystem == "com.sergeyaik.ricasso" AND eventMessage BEGINSWITH "started"' | grep "started:" | tail -1; }

updates_itself() {
    # The app under an old number. It has to find the latest release on GitHub by itself.
    latest=$(curl -sI https://github.com/LUTIISS/ricasso-app/releases/latest | tr -d '\r' | awk 'tolower($1) == "location:" { sub(/.*\/v/, "", $2); print $2 }')
    echo "the latest release is $latest"

    be_old
    # As it comes from a browser: macOS stops it, and `open` waits until somebody has read why.
    spctl --status
    mark 0181
    open "$app" &
    sleep 6
    screencapture -x "$out/40-stopped.png"
    # The process is there already, frozen, so only the dialog can tell.
    /tmp/hand com.apple.coreservices.uiagent has "Not Opened" > /dev/null && fine "macOS stops the downloaded app" || wrong "macOS lets a downloaded app through. Then the rest proves nothing"
    /tmp/hand com.apple.coreservices.uiagent click Done || pkill CoreServicesUIAgent
    sleep 1
    # What pressing Open Anyway in System Settings comes down to.
    mark 01c1
    open "$app" &
    until_true 10 runs && fine "let through by a person, it runs" || { wrong "It does not run after it was let through"; screencapture -x "$out/40-stopped-again.png"; pkill CoreServicesUIAgent; xattr -dr com.apple.quarantine "$app"; open "$app" & sleep 4; }
    until_true 90 '[[ -d "$shelf/Ricasso.app" ]]' && fine "it has found $latest and fetched it" || wrong "It has fetched nothing"
    keys m "control down, command down"
    sleep 1
    hand icon
    sleep 1
    /tmp/hand com.sergeyaik.ricasso has "Ricasso $latest is out" > /dev/null && wrong "It wants to restart while the microphone is muted" || fine "with a muted microphone it does not ask"
    keys m "control down, command down"
    sleep 1
    /tmp/hand com.sergeyaik.ricasso has "Ricasso $latest is out" > /dev/null || hand icon
    hand click "Stay awake"
    sleep 1
    reads "Ricasso $latest is out. Restarting takes a second, the Mac stays awake."
    look 41-update-offered 0.5
    before=$(pgrep -x Ricasso)
    hand click Update
    until_true 25 is_new && fine "it is $latest now and runs" || wrong "It is $(number "$app") after the update, running: $(pgrep -lx Ricasso)"
    look 42-updated 2
    xattr -p com.apple.quarantine "$app" > /dev/null 2>&1 && wrong "The new one is marked as downloaded" || fine "macOS has no reason to stop the new one"
    codesign --verify --strict --deep "$app" && fine "its signature is whole" || wrong "The signature is broken"
    # 0.2.0 does not know that it should go on with it. The next one that does finds the note and takes it up, see below.
    [[ "$latest" == 0.2.0 ]] || { until_true 5 keeps_awake && fine "the new one keeps the Mac awake as well" || wrong "The update has ended the wakefulness"; }
    [[ "$(in_front)" != Ricasso ]] && fine "whoever types goes on typing in $(in_front)" || wrong "The new one takes the keyboard away"
    last_start | grep -q "sound capture granted, typing true" && fine "the permissions have stayed" || wrong "The permissions are gone: $(last_start)"
    at_login && fine "it still opens at login" || wrong "It does not open at login any more"

    # Nobody presses anything: then the next start does it.
    be_old
    open "$app"
    [[ "$latest" != 0.2.0 ]] || { until_true 5 keeps_awake && fine "it goes on keeping the Mac awake, as the one before was told" || wrong "Nobody goes on keeping the Mac awake"; }
    until_true 90 '[[ -d "$shelf/Ricasso.app" ]]' || wrong "It has fetched nothing the second time"
    leave
    [[ "$(number "$app")" == 0.0.1 ]] || wrong "It was exchanged without a start"
    before=
    open "$app"
    until_true 25 is_new && fine "not asked, it is brought up to date at the next start" || wrong "It is $(number "$app") after the next start"
    [[ -e "$shelf" ]] && ls "$shelf"

    # The candidate again, for the rest.
    leave
    mv "$app" "$(mktemp -d)/"
    unzip -q Ricasso.zip -d /Applications
    open "$app"
    sleep 3
}

echo "=== Bringing itself up to date"
# An app accepts only archives that are signed like itself, and only the releases have this certificate. An app that was built on
# the spot would refuse them, the tests see to that.
certificate=e298bb45ed46a3aa4c18991aa8f6f768b5857726
if codesign -dr - "$app" 2>&1 | grep -q "$certificate"; then updates_itself; else echo "Not signed for the releases. This is tried before a release goes out."; fi

echo "=== Quiet"
sleep 20
before=$(ps -o cputime= -p "$(pgrep -x Ricasso)" | awk -F: '{ print $1 * 60 + $2 }')
sleep 40
after=$(ps -o cputime= -p "$(pgrep -x Ricasso)" | awk -F: '{ print $1 * 60 + $2 }')
awk -v a="$before" -v b="$after" 'BEGIN { printf "with everything closed it takes %.2f %% of a core\n", (b - a) / 40 * 100 }'
osascript -e 'quit app "Ricasso"'
sleep 4
pgrep -x Ricasso > /dev/null && wrong "The app does not quit"

echo "=== What the app has written down"
log show --last 15m --info --predicate 'subsystem == "com.sergeyaik.ricasso"' | cut -c1-600
crashes=$(find ~/Library/Logs/DiagnosticReports -name 'Ricasso*' 2> /dev/null)
[[ -z "$crashes" ]] || { wrong "The app has crashed"; head -c 6000 $crashes; }
echo "=== $problems problems"
exit $((problems > 0))
