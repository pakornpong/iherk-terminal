#!/bin/bash
# Builds a proper macOS .app bundle from the SwiftPM executable and installs
# it into /Applications. Idempotent — safe to re-run after code changes.
set -euo pipefail

APP_NAME="iherk-terminal"
BUNDLE_ID="com.iherk.terminal"
EXEC_NAME="IherkTerminal"

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$PROJECT_DIR/.build/release"
DIST_DIR="$PROJECT_DIR/.build/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
ICON_SOURCE="$PROJECT_DIR/Sources/IherkTerminal/Resources/AppIcon.png"

echo "▸ swift build -c release"
cd "$PROJECT_DIR"
swift build -c release

echo "▸ Preparing bundle at $APP_BUNDLE"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

echo "▸ Copying executable"
cp "$BUILD_DIR/$EXEC_NAME" "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME"

# SwiftPM generates a resource bundle for `Bundle.module` when a target has
# resources. Copy it into Contents/Resources next to Info.plist so runtime
# lookup finds AppIcon.png etc.
if [ -d "$BUILD_DIR/${EXEC_NAME}_${EXEC_NAME}.bundle" ]; then
    echo "▸ Copying SwiftPM resource bundle"
    cp -R "$BUILD_DIR/${EXEC_NAME}_${EXEC_NAME}.bundle" "$APP_BUNDLE/Contents/Resources/"
fi

# Copy Bundle.module resources from dependency targets that ship them
# (e.g. SwiftTerm's Shaders.metal, swift-crypto's PrivacyInfo).
for dep_bundle in "$BUILD_DIR"/*_*.bundle; do
    name="$(basename "$dep_bundle")"
    [ "$name" = "${EXEC_NAME}_${EXEC_NAME}.bundle" ] && continue
    if [ -d "$dep_bundle" ]; then
        cp -R "$dep_bundle" "$APP_BUNDLE/Contents/Resources/"
    fi
done

# Build .icns from AppIcon.png (if present) so Finder / Dock get a proper
# multi-size icon.
if [ -f "$ICON_SOURCE" ]; then
    echo "▸ Building AppIcon.icns"
    ICONSET="$(mktemp -d)/AppIcon.iconset"
    mkdir -p "$ICONSET"
    sips -z 16 16     "$ICON_SOURCE" --out "$ICONSET/icon_16x16.png"     >/dev/null
    sips -z 32 32     "$ICON_SOURCE" --out "$ICONSET/icon_16x16@2x.png"  >/dev/null
    sips -z 32 32     "$ICON_SOURCE" --out "$ICONSET/icon_32x32.png"     >/dev/null
    sips -z 64 64     "$ICON_SOURCE" --out "$ICONSET/icon_32x32@2x.png"  >/dev/null
    sips -z 128 128   "$ICON_SOURCE" --out "$ICONSET/icon_128x128.png"   >/dev/null
    sips -z 256 256   "$ICON_SOURCE" --out "$ICONSET/icon_128x128@2x.png" >/dev/null
    sips -z 256 256   "$ICON_SOURCE" --out "$ICONSET/icon_256x256.png"   >/dev/null
    sips -z 512 512   "$ICON_SOURCE" --out "$ICONSET/icon_256x256@2x.png" >/dev/null
    sips -z 512 512   "$ICON_SOURCE" --out "$ICONSET/icon_512x512.png"   >/dev/null
    cp "$ICON_SOURCE" "$ICONSET/icon_512x512@2x.png"
    iconutil -c icns "$ICONSET" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
    rm -rf "$(dirname "$ICONSET")"
fi

echo "▸ Writing Info.plist"
cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/property-list-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>${EXEC_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>iherk terminal</string>
    <key>CFBundleShortVersionString</key>
    <string>1.1</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.developer-tools</string>
</dict>
</plist>
PLIST

# Ad-hoc sign so Gatekeeper doesn't complain when the app is first run.
echo "▸ Ad-hoc code signing"
codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true

# Install to /Applications
DEST="/Applications/${APP_NAME}.app"
echo "▸ Installing to $DEST"
if [ -d "$DEST" ]; then
    # Terminate any running copy first so we don't hit "Resource busy".
    pkill -f "$DEST/Contents/MacOS/$EXEC_NAME" 2>/dev/null || true
    rm -rf "$DEST"
fi
cp -R "$APP_BUNDLE" "$DEST"

echo ""
echo "✓ Installed:  $DEST"
echo "  Launch with: open '$DEST'"
