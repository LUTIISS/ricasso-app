# Eyes, ears and hands for the scripts that use the app on a clean Mac. They set `here`, and `out` when they take pictures.
[[ -n "${CI:-}" ]] || { echo "This takes over the pointer, the keyboard, the clipboard and the sound. It runs on GitHub, see .github/actions." >&2; exit 1; }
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

# load <seconds>: how much of one core the app takes, in percent.
load() {
    local pid before
    pid=$(pgrep -x Ricasso | head -1)
    spent() { ps -o cputime= -p "$pid" | awk -F: '{ print $1 * 60 + $2 }'; }
    before=$(spent)
    sleep "$1"
    awk -v a="$before" -v b="$(spent)" -v s="$1" 'BEGIN { printf "%.2f", (b - a) / s * 100 }'
}

# level [seconds] [what]: how loud it is. While macOS waits for an answer about the microphone, the device stands still.
level() {
    sox -q -t coreaudio "BlackHole 2ch" -n trim 0 "${1:-1.5}" stat > /tmp/level.txt 2>&1 &
    local pid=$!
    for _ in $(seq 1 60); do jobs -r -p | grep -q "^$pid$" || break; sleep 0.2; done
    if jobs -r -p | grep -q "^$pid$"; then kill -9 $pid; echo stuck; return; fi
    awk -v what="${2:-RMS     amplitude}" 'index($0, what) == 1 { print $NF }' /tmp/level.txt
}
is_between() { awk -v v="$1" -v a="$2" -v b="$3" 'BEGIN { exit !(v ~ /^-?[0-9.]+$/ && v + 0 >= a && v + 0 <= b) }'; }
between() { if is_between "$2" "$3" "$4"; then fine "$1: $2"; else wrong "$1: $2 instead of $3 to $4"; fi; }

# An app that hums.
make_tone() {
    local app=/Applications/Tone.app/Contents
    mkdir -p "$app/MacOS"
    plutil -create xml1 "$app/Info.plist"
    for pair in CFBundleIdentifier=com.example.tone CFBundleName=Tone CFBundleExecutable=Tone CFBundlePackageType=APPL CFBundleShortVersionString=1.0; do
        plutil -insert "${pair%%=*}" -string "${pair#*=}" "$app/Info.plist"
    done
    swiftc -O -o "$app/MacOS/Tone" "$here/Tone.swift" && codesign --force --sign - /Applications/Tone.app
}

swiftc -O -o /tmp/hand "$here/hand.swift" || exit 1
