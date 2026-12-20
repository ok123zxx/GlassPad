#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="$ROOT_DIR/build/GlassPad.app"
MACOS_DIR="$APP_DIR/Contents/MacOS"
RES_DIR="$APP_DIR/Contents/Resources"
BUNDLE_ID="${GLASSPAD_BUNDLE_ID:-com.glasspad.app}"
INSTALL_APP="${INSTALL_APP:-1}"

mkdir -p "$MACOS_DIR" "$RES_DIR"

echo "Compiling GlassPad..."
swiftc \
  -swift-version 5 \
  -O \
  -parse-as-library \
  -framework AppKit \
  -framework SwiftUI \
  -framework IOKit \
  -framework CoreGraphics \
  -framework ApplicationServices \
  -framework Carbon \
  "$ROOT_DIR"/Sources/*.swift \
  -o "$MACOS_DIR/GlassPad"

cp "$ROOT_DIR/Info.plist" "$APP_DIR/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$APP_DIR/Contents/Info.plist"
printf 'APPL????' > "$APP_DIR/Contents/PkgInfo"

# Signing identity resolution:
# 1. Explicit GLASSPAD_SIGN_IDENTITY env var
# 2. First available local Code Signing identity in Keychain (preserves macOS TCC permissions across rebuilds)
# 3. Ad-hoc fallback ("-")
SIGN_ID="${GLASSPAD_SIGN_IDENTITY:-}"
if [[ -z "$SIGN_ID" ]]; then
  SIGN_ID="$(security find-identity -p codesigning 2>/dev/null | awk '/1\)/ {print $2; exit}' || true)"
fi

if [[ -n "$SIGN_ID" ]]; then
  echo "Code-signing with Keychain identity ($SIGN_ID)..."
  codesign --force --deep --sign "$SIGN_ID" --identifier "$BUNDLE_ID" "$APP_DIR"
else
  echo "Code-signing (ad-hoc fallback; create a local Code Signing cert in Keychain to keep TCC grants across rebuilds)..."
  codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$APP_DIR"
fi

if [[ "$INSTALL_APP" == "1" ]]; then
  INSTALL_DIR="/Applications/GlassPad.app"
  rm -rf "$INSTALL_DIR"
  ditto "$APP_DIR" "$INSTALL_DIR"
  echo "Designated requirement:"
  codesign -d -r- "$INSTALL_DIR" 2>&1 || true
  echo "Built and installed successfully: $INSTALL_DIR"
else
  echo "Designated requirement:"
  codesign -d -r- "$APP_DIR" 2>&1 || true
  echo "Built successfully: $APP_DIR (skipped /Applications install)"
fi
