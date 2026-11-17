#!/bin/bash
# Build DSH Quota.app from source with the command-line toolchain.
#
#   scripts/build.sh            build release DSHQuota.app in build/
#   scripts/build.sh --run      build, then replace the running copy
#
# The Swift sources are compiled directly with swiftc (no Xcode project), then
# wrapped in a minimal .app bundle so macOS can launch it as a menu-bar app.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

BUILD="$ROOT/.build"
APP="$ROOT/build/DSHQuota.app"
SDK="$(xcrun --show-sdk-path)"
TARGET="arm64-apple-macosx13.0"
[ "$(uname -m)" = "x86_64" ] && TARGET="x86_64-apple-macosx13.0"

mkdir -p "$BUILD/tmp" "$BUILD/modulecache"
export TMPDIR="$BUILD/tmp"

echo "==> compiling"
swiftc -O -module-name DSHQuota \
  -target "$TARGET" -sdk "$SDK" \
  -module-cache-path "$BUILD/modulecache" \
  -o "$BUILD/DSHQuota" \
  Sources/DSHQuota/*.swift

echo "==> bundling"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/DSHQuota" "$APP/Contents/MacOS/DSHQuota"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleExecutable</key>
  <string>DSHQuota</string>
  <key>CFBundleIdentifier</key>
  <string>local.dsh.quota</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>DSH Quota</string>
  <key>CFBundleDisplayName</key>
  <string>DSH 额度</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

echo "==> signing (ad-hoc)"
codesign --force --sign - "$APP" >/dev/null 2>&1 || echo "   (ad-hoc signing skipped)"

echo "built: $APP"

if [ "${1:-}" = "--run" ]; then
  pkill -x DSHQuota 2>/dev/null || true
  open "$APP"
  echo "launched"
fi
