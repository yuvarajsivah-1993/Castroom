#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p build dist
if [[ ! -f build/Castroom.icns || assets/Castroom.png -nt build/Castroom.icns ]]; then bash icons.sh; fi
if [[ ${1:-all} != tv ]]; then
app=dist/Castroom.app/Contents
mkdir -p "$app/MacOS" "$app/Resources"
for arch in arm64 x86_64; do
  swiftc -O -whole-module-optimization -target "$arch-apple-macosx12.0" -module-cache-path build/cache mac/*.swift -o "build/sender-$arch"
done
lipo -create build/sender-arm64 build/sender-x86_64 -output "$app/MacOS/Castroom"
cp build/Castroom.icns "$app/Resources/"
cp mac/Info.plist "$app/"
codesign --force -s - dist/Castroom.app
codesign --verify --strict dist/Castroom.app
lipo "$app/MacOS/Castroom" -verify_arch arm64 x86_64
fi
if [[ ${1:-all} != mac ]]; then
sdk=${CASTROOM_SDK:-${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}}}
bt=$sdk/build-tools/34.0.0
jar=$sdk/platforms/android-34/android.jar
export JAVA_HOME=$(/usr/libexec/java_home -v 17 2>/dev/null || echo /opt/homebrew/opt/openjdk@17)
mkdir -p build/classes
javac --release 8 -cp "$jar" -d build/classes tv/*.java
"$bt/d8" --lib "$jar" --min-api 26 --output build build/classes/local/castroom/tv/*.class
"$bt/aapt" package -f -M tv/AndroidManifest.xml -S tv/res -I "$jar" -F build/base.apk
(cd build && "$bt/aapt" add base.apk classes.dex)
"$bt/zipalign" -f 4 build/base.apk build/aligned.apk
export CASTROOM_KEY_PASSWORD="${CASTROOM_KEY_PASSWORD:-android}"
if [[ -z "${KEYSTORE:-}" ]]; then
  KEYSTORE=build/debug.keystore
  if [[ ! -f "$KEYSTORE" ]]; then
    keytool -genkeypair -keystore "$KEYSTORE" -storepass:env CASTROOM_KEY_PASSWORD -keypass:env CASTROOM_KEY_PASSWORD -alias androiddebugkey -keyalg RSA -validity 10000 -dname "CN=Android Debug"
  fi
fi
"$bt/apksigner" sign --ks "$KEYSTORE" --ks-pass env:CASTROOM_KEY_PASSWORD --out dist/Castroom.apk build/aligned.apk
"$bt/apksigner" verify dist/Castroom.apk
fi
