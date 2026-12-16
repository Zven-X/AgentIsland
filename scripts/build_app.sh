#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="AntigravityIsland"
BUNDLE_ID="com.antigravity.island"
APP_VERSION="${APP_VERSION:-1.0.0}"
APP_BUILD="${APP_BUILD:-1}"
UNIVERSAL="${UNIVERSAL:-0}"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
HELPERS_DIR="$CONTENTS_DIR/Helpers"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

BUILD_FLAGS=(-c release --disable-sandbox)
if [[ "$UNIVERSAL" == "1" ]]; then
  BUILD_FLAGS+=(--arch arm64 --arch x86_64)
  echo "==> Building universal (arm64 + x86_64) release binaries (v$APP_VERSION, build $APP_BUILD)..."
else
  echo "==> Building release binaries (v$APP_VERSION, build $APP_BUILD)..."
fi

cd "$ROOT_DIR"
swift build "${BUILD_FLAGS[@]}"

BIN_DIR="$(swift build "${BUILD_FLAGS[@]}" --show-bin-path)"
MAIN_BIN="$BIN_DIR/$APP_NAME"
HOOK_BIN="$BIN_DIR/agy-island-hook"

if [[ ! -x "$MAIN_BIN" ]] || [[ ! -x "$HOOK_BIN" ]]; then
  echo "Error: expected binaries not found in $BIN_DIR" >&2
  exit 1
fi

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$HELPERS_DIR" "$RESOURCES_DIR"

cp "$MAIN_BIN" "$MACOS_DIR/$APP_NAME"
cp "$HOOK_BIN" "$HELPERS_DIR/agy-island-hook"
chmod +x "$MACOS_DIR/$APP_NAME" "$HELPERS_DIR/agy-island-hook"

echo "==> Generating AppIcon.icns..."
swift "$ROOT_DIR/scripts/generate_icon.swift" "$RESOURCES_DIR/AppIcon.icns"

echo "==> Writing Info.plist..."
cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>$APP_NAME</string>
  <key>CFBundleDisplayName</key>
  <string>Antigravity Island</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$APP_VERSION</string>
  <key>CFBundleVersion</key>
  <string>$APP_BUILD</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSUserNotificationAlertStyle</key>
  <string>alert</string>
</dict>
</plist>
EOF

echo "==> Ad-hoc code signing..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo ""
echo "✅ Build succeeded: $APP_BUNDLE"
echo "Run with: open \"$APP_BUNDLE\""
