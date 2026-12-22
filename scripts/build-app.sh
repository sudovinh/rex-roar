#!/bin/sh
# Build "Rex Roar.app" into DEST (default: ./.build). Needs the Swift toolchain.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
DEST=${1:-$ROOT/.build}
APP="$DEST/Rex Roar.app"
VERSION=$(sed -n 's/^M.version = "\(.*\)"$/\1/p' "$ROOT/lua/rex-roar/init.lua")

swift build -c release --package-path "$ROOT/app" >&2
BIN=$(swift build -c release --package-path "$ROOT/app" --show-bin-path)

# Put it together beside the old app and swap it in at the end, so a failed step leaves
# the old one in place.
FINAL=$APP
APP="$DEST/.Rex Roar.new.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/RexRoar" "$APP/Contents/MacOS/RexRoar"
cp "$ROOT/lua/rex-roar/feed.lua" "$ROOT/lua/rex-roar/status.lua" "$APP/Contents/Resources/"
# The icon is drawn by the app itself, from the Rex installed on this machine.
ICONSET=$(mktemp -d)/AppIcon.iconset
"$APP/Contents/MacOS/RexRoar" --icon "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"
# The commit it was built from, so the updater can check the plugin tag against it.
COMMIT_KEY=
if [ "$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null)" = "$(cd "$ROOT" && pwd -P)" ]; then
  COMMIT_KEY="<key>RexRoarCommit</key><string>$(git -C "$ROOT" rev-parse HEAD)</string>"
fi
cat >"$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>RexRoar</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>com.sudovinh.rex-roar</string>
  <key>CFBundleName</key><string>Rex Roar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  $COMMIT_KEY
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>CFBundleURLTypes</key>
  <array><dict>
    <key>CFBundleURLName</key><string>com.sudovinh.rex-roar</string>
    <key>CFBundleURLSchemes</key><array><string>rexroar</string></array>
  </dict></array>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP" >&2
rm -rf "$FINAL"
mv "$APP" "$FINAL"
printf '%s\n' "$FINAL"
