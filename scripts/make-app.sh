#!/bin/sh
# Builds LockIn.app in the project folder. A real bundle gets a Dock icon, a normal window and
# keyboard focus, which the bare `swift run` executable does not reliably get.
# `scripts/make-app.sh install` also copies it to /Applications so Finder, Spotlight and Launchpad find it.
set -eu
cd "$(dirname "$0")/.."
swift build
app=LockIn.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
iconset="$(mktemp -d)/AppIcon.iconset"; mkdir -p "$iconset"
for size in 16 32 128 256 512; do
  sips -z $size $size assets/icon-1024.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) assets/icon-1024.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
cp .build/debug/LockIn "$app/Contents/MacOS/LockIn"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.lockin.app</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleName</key><string>Lock In</string>
  <key>CFBundleExecutable</key><string>LockIn</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
echo "Built $PWD/$app"
if [ "${1:-}" = "install" ]; then
  dest=/Applications
  [ -w "$dest" ] || dest="$HOME/Applications"   # non-admin users: no password, personal folder instead
  mkdir -p "$dest"
  # Only ever replace our own app: check every copy before removing any of them.
  for old in "$HOME/Applications/$app" "/Applications/$app"; do
    [ -e "$old" ] || continue
    id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$old/Contents/Info.plist" 2>/dev/null || true)"
    if [ "$id" != "dev.lockin.app" ]; then
      echo "Not installing: $old is not Lock In (bundle id: ${id:-unreadable}). Move it, then run again." >&2
      exit 1
    fi
  done
  rm -rf "$HOME/Applications/$app" "/Applications/$app" 2>/dev/null || true
  cp -R "$app" "$dest/$app"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$dest/$app"
  mdimport "$dest/$app" 2>/dev/null || true
  echo "Installed $dest/$app"
fi
