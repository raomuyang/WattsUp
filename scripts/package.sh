#!/bin/bash
# package.sh — Create DMG installer for WattsUp
set -euo pipefail

APP_NAME="WattsUp"
VERSION="2.0.0"
BUNDLE_ID="com.wattsup.app"
UNSIGNED=false
OUTPUT_PATH=""

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

Options:
  -o, --output <path>     Write DMG to the specified path
      --unsigned          Append -unsigned to the default DMG filename
      --version <ver>     Override bundle/DMG version (default: $VERSION)
  -h, --help              Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -o|--output)
            [[ $# -ge 2 ]] || { echo "Error: $1 requires a path argument." >&2; exit 2; }
            OUTPUT_PATH="$2"
            shift 2
            ;;
        --unsigned)
            UNSIGNED=true
            shift
            ;;
        --version)
            [[ $# -ge 2 ]] || { echo "Error: $1 requires a version argument." >&2; exit 2; }
            VERSION="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Error: unknown option '$1'" >&2
            usage >&2
            exit 2
            ;;
    esac
done

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
BUILD_DIR="$PROJECT_DIR/.build/release"
PACKAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/wattsup-package.XXXXXX")"

cleanup() {
    rm -rf "$PACKAGE_DIR"
}
trap cleanup EXIT

if [[ -n "$OUTPUT_PATH" ]]; then
    DMG_PATH="$OUTPUT_PATH"
elif [[ "$UNSIGNED" == true ]]; then
    DMG_PATH="$PROJECT_DIR/.build/$APP_NAME-$VERSION-unsigned.dmg"
else
    DMG_PATH="$PROJECT_DIR/.build/$APP_NAME-$VERSION.dmg"
fi

if [[ ! -x "$BUILD_DIR/WattsUp" || ! -x "$BUILD_DIR/wattsup-daemon" ]]; then
    echo "Error: release binaries not found in $BUILD_DIR. Run ./build.sh first." >&2
    exit 1
fi

echo "=== Preparing package staging directory ==="
mkdir -p "$(dirname "$DMG_PATH")"

echo "=== Creating .app bundle ==="
APP_BUNDLE="$PACKAGE_DIR/$APP_NAME.app"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

# Copy binary
cp "$BUILD_DIR/WattsUp" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

# Copy icon
if [[ -f "$PROJECT_DIR/Resources/AppIcon.icns" ]]; then
    cp "$PROJECT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

# Copy daemon binary to app resources (for manual installation)
cp "$BUILD_DIR/wattsup-daemon" "$APP_BUNDLE/Contents/Resources/wattsup-daemon"

# Create Info.plist
cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleVersion</key>
    <string>$VERSION</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleSignature</key>
    <string>????</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

cp "$SCRIPT_DIR/manage-daemon.sh" "$APP_BUNDLE/Contents/Resources/manage-daemon.sh"
codesign --force --sign - "$APP_BUNDLE/Contents/Resources/wattsup-daemon"
codesign --force --sign - "$APP_BUNDLE"

echo "=== Creating DMG (drag-and-drop) ==="
rm -f "$DMG_PATH"

# Create temporary DMG directory
DMG_DIR="$PACKAGE_DIR/dmg"
mkdir -p "$DMG_DIR"
cp -R "$APP_BUNDLE" "$DMG_DIR/"

# Create symlink to /Applications for drag-install
ln -s /Applications "$DMG_DIR/Applications"

# Create DMG (retry briefly if macOS disk arbitration reports Resource busy in headless CI)
for attempt in 1 2 3; do
    if hdiutil create \
        -volname "$APP_NAME" \
        -srcfolder "$DMG_DIR" \
        -ov \
        -format UDZO \
        "$DMG_PATH"; then
        break
    fi
    if [[ "$attempt" -eq 3 ]]; then
        echo "Error: hdiutil create failed after 3 attempts." >&2
        exit 1
    fi
    echo "hdiutil create attempt $attempt failed; retrying..." >&2
    sleep 2
done

echo ""
echo "=== Package complete ==="
echo "DMG: $DMG_PATH"
echo "Size: $(du -h "$DMG_PATH" | cut -f1)"
echo "Signing: ad-hoc signed (not Developer ID signed or notarized)"
echo ""
echo "To install:"
echo "  1. Open $DMG_PATH"
echo "  2. Drag WattsUp.app to Applications"
echo "  3. Launch WattsUp from Applications (if Gatekeeper prompts on an unsigned test build, right-click -> Open or run: xattr -dr com.apple.quarantine /Applications/WattsUp.app)"
echo "  4. In Settings, click 'Install' under Collector to enable background monitoring"
echo ""
echo "The daemon will be installed from within the app with administrator privileges."
