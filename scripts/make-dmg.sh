#!/bin/bash
# Builds the app and packs it into dist/Screen-Recorder-<version>.dmg: the app, a link to
# /Applications and the app icon as the volume icon.
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build-app.sh
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
NAME="Screen Recorder"
OUT="dist/Screen-Recorder-$VERSION.dmg"
STAGE="build/dmg"
RW="build/dmg-rw.dmg"
MOUNT="build/dmg-mount"

rm -rf "$STAGE" "$RW" "$MOUNT" "$OUT"
mkdir -p "$STAGE" dist
ditto "build/$NAME.app" "$STAGE/$NAME.app"
ln -s /Applications "$STAGE/Applications"
cp Resources/AppIcon.icns "$STAGE/.VolumeIcon.icns"

hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW "$RW"
mkdir -p "$MOUNT"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$MOUNT" "$RW"
SetFile -a C "$MOUNT"          # use .VolumeIcon.icns
SetFile -a V "$MOUNT/.VolumeIcon.icns"
hdiutil detach -quiet "$MOUNT"
hdiutil convert -quiet "$RW" -format ULFO -o "$OUT"
rm -rf "$STAGE" "$RW" "$MOUNT"
echo "Built $OUT ($(du -h "$OUT" | cut -f1))"
