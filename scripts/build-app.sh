#!/bin/bash
# Builds "build/Screen Recorder.app" (release, arm64 + x86_64) and signs it.
# Signs with the "Screen Recorder Local Signing" certificate if it exists (see setup-signing.sh),
# so the Screen Recording permission survives rebuilds. Otherwise signs ad hoc.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/Screen Recorder.app"
IDENTITY="${SIGN_IDENTITY:-Screen Recorder Local Signing}"

swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/ScreenRecorder"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ScreenRecorder"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"

if security find-identity -p codesigning | grep -q "\"$IDENTITY\""; then
    codesign --force --options runtime --entitlements Resources/ScreenRecorder.entitlements \
        --sign "$IDENTITY" "$APP"
    echo "Signed with \"$IDENTITY\""
else
    codesign --force --options runtime --entitlements Resources/ScreenRecorder.entitlements --sign - "$APP"
    echo "Signed ad hoc. macOS asks for Screen Recording permission again after every rebuild;"
    echo "run scripts/setup-signing.sh once to avoid that."
fi
echo "Built $APP"
