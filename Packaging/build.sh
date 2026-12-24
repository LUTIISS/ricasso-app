#!/bin/zsh
# Builds dist/Ricasso.app and dist/Ricasso.zip.
set -euo pipefail
cd "${0:A:h}/.."

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
version=$(cat Packaging/version)
build=$(date +%Y%m%d%H%M)
signing="${RICASSO_SIGNING:-$HOME/.config/ricasso-signing}"
app="dist/Ricasso.app"

swift build -c release --product Ricasso
swift build -c release --product RicassoStage
binaries=$(swift build -c release --show-bin-path)

rm -rf dist
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" dist/icon
cp "$binaries/Ricasso" "$app/Contents/MacOS/Ricasso"
# The linker leaves notes for the debugger, with every path of this Mac in them. The names of functions stay, for crash reports.
strip -S "$app/Contents/MacOS/Ricasso"
sed -e "s/VERSION/$version/" -e "s/BUILD/$build/" Packaging/Info.plist > "$app/Contents/Info.plist"
# The words macOS itself says for the app, when it asks for permissions.
cp -R Packaging/en.lproj Packaging/ru.lproj "$app/Contents/Resources/"

"$binaries/RicassoStage" dist/icon icon
iconset=dist/icon/AppIcon.iconset
mkdir -p "$iconset"
# A drawing of its own for the smallest sizes: fewer tools, wider gaps.
draw() { sips -z $1 $1 "dist/icon/$( (( $1 > 32 )) && echo icon || echo icon-small ).png" --out "$iconset/$2" > /dev/null; }
for size in 16 32 128 256 512; do
    draw $size "icon_${size}x${size}.png"
    draw $((size * 2)) "icon_${size}x${size}@2x.png"
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
rm -rf dist/icon

sign=(codesign --force --sign -)
if [[ -f "$signing/ricasso.p12" ]]; then
    # A keychain for the next few seconds only, so that nothing has to be unlocked or trusted by hand. It gets a home folder
    # of its own: before macOS 27 codesign finds a key only in the keychains on the list of the account, and that list is not
    # ours to change.
    home=$(mktemp -d)
    mkdir -p "$home/Library/Preferences"
    keychain="$home/ricasso.keychain-db"
    secret=$(uuidgen)
    there() { HOME="$home" "$@"; }
    there security create-keychain -p "$secret" "$keychain"
    trap 'there security delete-keychain "$keychain"; rm -rf "$home"' EXIT
    there security list-keychains -d user -s "$keychain"
    there security unlock-keychain -p "$secret" "$keychain"
    there security import "$signing/ricasso.p12" -k "$keychain" -P "$(cat "$signing/password")" -T /usr/bin/codesign > /dev/null
    there security set-key-partition-list -S apple-tool:,apple: -s -k "$secret" "$keychain" > /dev/null
    identity=$(there security find-identity -p codesigning "$keychain" | awk '/Ricasso Local Signing/ { print $2; exit }')
    sign=(there codesign --force --keychain "$keychain" --sign "$identity")
else
    echo "No certificate in $signing (see make-certificate.sh). Signing ad hoc: macOS will ask for all permissions again."
fi
"${sign[@]}" --identifier com.sergeyaik.ricasso "$app"
codesign --verify --strict "$app"
# Without the attributes of this Mac: some unpackers turn them into files, and those break the signature.
ditto -c -k --norsrc --noextattr --keepParent "$app" dist/Ricasso.zip

# The same app under an old number, for the clean Macs: there it has to find the latest release and take its place.
old="$(mktemp -d)/Ricasso.app"
ditto "$app" "$old"
plutil -replace CFBundleShortVersionString -string 0.0.1 "$old/Contents/Info.plist"
"${sign[@]}" --identifier com.sergeyaik.ricasso "$old"
ditto -c -k --norsrc --noextattr --keepParent "$old" dist/Ricasso-old.zip
du -sh "$app" dist/Ricasso.zip
