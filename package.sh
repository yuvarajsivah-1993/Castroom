#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
name=Castroom-1.3
detach(){
    for wait in 2 5 10 15; do
        sleep "$wait"
        if hdiutil detach "$1"; then return 0; fi
    done
    return 1
}
root=$(mktemp -d "$PWD/build/image.XXXXXX")
mkdir "$root/check"
mkdir "$root/write"
hdiutil create -size 64m -fs HFS+ -volname "Castroom" "$root/temp.dmg"
hdiutil attach -nobrowse -mountpoint "$root/write" "$root/temp.dmg"
trap 'detach "$root/write"' EXIT
ditto dist/Castroom.app "$root/write/Castroom.app"
cp docs/walkthrough.mp4 "$root/write/Walkthrough.mp4"
cp dist/Castroom.apk "$root/write/Castroom.apk"
ln -s /Applications "$root/write/Applications"
cp build/Castroom.icns "$root/write/.VolumeIcon.icns"
SetFile -a C "$root/write"
detach "$root/write"
trap - EXIT
hdiutil convert "$root/temp.dmg" -format UDZO -o "$root/$name.dmg"
hdiutil verify "$root/$name.dmg"
hdiutil attach -readonly -nobrowse -mountpoint "$root/check" "$root/$name.dmg"
trap 'detach "$root/check"' EXIT
app="$root/check/Castroom.app"
codesign --verify --deep --strict "$app"
lipo "$app/Contents/MacOS/Castroom" -verify_arch arm64 x86_64
test "$(readlink "$root/check/Applications")" = /Applications
test -s "$app/Contents/Resources/Castroom.icns"
cmp "$app/Contents/MacOS/Castroom" dist/Castroom.app/Contents/MacOS/Castroom
cmp docs/walkthrough.mp4 "$root/check/Walkthrough.mp4"
cmp dist/Castroom.apk "$root/check/Castroom.apk"
cp "$root/$name.dmg" dist/
ditto -c -k --keepParent dist/Castroom.app dist/Castroom-Mac.zip

bundle="$root/$name-bundle"
mkdir "$bundle"
cp "dist/$name.dmg" dist/Castroom.apk README.md LICENSE "$bundle/"
ditto docs "$bundle/docs"
ditto -c -k --keepParent "$bundle" "dist/$name-bundle.zip"
cp docs/walkthrough.mp4 dist/
(cd dist && shasum -a 256 "$name.dmg" "$name-bundle.zip" Castroom.apk Castroom-Mac.zip walkthrough.mp4 >SHA256SUMS)
