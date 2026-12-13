#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# == 0 ]]; then
    swift build -c release
    bin="$(swift build -c release --show-bin-path)"
else
    bin="$1"
fi
out="$PWD/dist"
mkdir -p "$out"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/image"
app="$stage/image/Notchburn.app"
mkdir -p "$app/Contents/"{MacOS,Resources,Helpers}
cp Resources/Info.plist "$app/Contents/"
cp Resources/{OpenUI-LICENSE.txt,Notchburn.icns} "$app/Contents/Resources/"
cp "$bin/Notchburn" "$app/Contents/MacOS/"
cp "$bin/nb" "$app/Contents/Helpers/"
xattr -cr "$app"
codesign --force --sign - "$app/Contents/Helpers/nb"
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
ditto -c -k --keepParent "$app" "$out/Notchburn-macOS.zip"
ln -s /Applications "$stage/image/Applications"
hdiutil makehybrid -hfs -hfs-volume-name Notchburn -o "$stage/raw.dmg" "$stage/image"
hdiutil convert -ov "$stage/raw.dmg" -format UDZO -o "$out/Notchburn.dmg"
hdiutil verify "$out/Notchburn.dmg"
