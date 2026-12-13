#!/bin/sh
# Builds "Cursor Bridge.app" with the Command Line Tools (no Xcode needed).
#   ./build.sh            build into ./build
#   ./build.sh install    also copy to /Applications and start it
set -e
cd "$(dirname "$0")"
APP="build/Cursor Bridge.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"   # from make_icon.swift
swiftc -O -target arm64-apple-macos13 -swift-version 5 \
  -framework AppKit -framework IOKit -framework ServiceManagement \
  Sources/*.swift -o "$APP/Contents/MacOS/CursorBridge"
# Sign with a stable local identity when present (default "Cursor Bridge Signing",
# override with SIGN_IDENTITY=...), so the Accessibility permission survives
# rebuilds. Without one, fall back to ad-hoc signing.
IDENTITY="${SIGN_IDENTITY:-Cursor Bridge Signing}"
if security find-identity -p codesigning | grep -q "\"$IDENTITY\""; then
  codesign --force --sign "$IDENTITY" --identifier local.cursorbridge "$APP"
else
  echo "note: signing identity \"$IDENTITY\" not found, using ad-hoc signing"
  codesign --force --sign - --identifier local.cursorbridge "$APP"
fi
echo "built: $APP"
if [ "$1" = "install" ]; then
  pkill -x CursorBridge 2>/dev/null || true
  rm -rf "/Applications/Cursor Bridge.app"
  ditto "$APP" "/Applications/Cursor Bridge.app"
  rm -rf "$APP"   # one copy only, so Spotlight and Launchpad show a single app
  open "/Applications/Cursor Bridge.app"
  echo "installed: /Applications/Cursor Bridge.app"
fi
