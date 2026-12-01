#!/bin/bash
# package.sh — Create DMG installer for WattsUp
set -euo pipefail

APP_NAME="WattsUp"
VERSION="0.1.0"
BUNDLE_ID="com.wattsup.app"
DAEMON_ID="com.wattsup.daemon"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
BUILD_DIR="$PROJECT_DIR/.build/release"
PACKAGE_DIR="$PROJECT_DIR/.build/package"
DMG_PATH="$PROJECT_DIR/.build/$APP_NAME-$VERSION.dmg"
PKG_PATH="$PROJECT_DIR/.build/$APP_NAME-$VERSION-Installer.pkg"

echo "=== Cleaning package directory ==="
rm -rf "$PACKAGE_DIR"
mkdir -p "$PACKAGE_DIR"

echo "=== Creating .app bundle ==="
APP_BUNDLE="$PACKAGE_DIR/$APP_NAME.app"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

# Copy binary
cp "$BUILD_DIR/WattsUp" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

# Copy icon
if [ -f "$PROJECT_DIR/Resources/AppIcon.icns" ]; then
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

echo "=== Creating daemon installer script ==="
cat > "$APP_BUNDLE/Contents/Resources/install-daemon.sh" <<'INSTALLER'
#!/bin/bash
# Install WattsUp daemon
set -euo pipefail

DAEMON_BIN="$1"
DAEMON_PLIST="/Library/LaunchDaemons/com.wattsup.daemon.plist"
DATA_DIR="/Library/Application Support/WattsUp"

echo "Installing WattsUp daemon..."

# Copy daemon binary
cp "$DAEMON_BIN" /usr/local/bin/wattsup-daemon
chmod 755 /usr/local/bin/wattsup-daemon

# Create data directory
mkdir -p "$DATA_DIR"
chmod 755 "$DATA_DIR"

# Create launchd plist
cat > "$DAEMON_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.wattsup.daemon</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/local/bin/wattsup-daemon</string>
        <string>--interval</string>
        <string>5</string>
        <string>--data-dir</string>
        <string>/Library/Application Support/WattsUp</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>StandardOutPath</key>
    <string>$DATA_DIR/daemon.log</string>
    <key>StandardErrorPath</key>
    <string>$DATA_DIR/daemon.err.log</string>
</dict>
</plist>
PLIST

chmod 644 "$DAEMON_PLIST"

# Load the daemon
launchctl load "$DAEMON_PLIST"

echo "WattsUp daemon installed and started."
echo "Auto-start enabled at login."
INSTALLER

chmod +x "$APP_BUNDLE/Contents/Resources/install-daemon.sh"

# Create uninstall script
cat > "$APP_BUNDLE/Contents/Resources/uninstall-daemon.sh" <<'UNINSTALLER'
#!/bin/bash
# Uninstall WattsUp daemon
echo "Uninstalling WattsUp daemon..."

# Stop and unload daemon
sudo launchctl unload /Library/LaunchDaemons/com.wattsup.daemon.plist 2>/dev/null || true
sudo killall wattsup-daemon 2>/dev/null || true

# Remove files
sudo rm -f /usr/local/bin/wattsup-daemon
sudo rm -f /Library/LaunchDaemons/com.wattsup.daemon.plist

echo "WattsUp daemon uninstalled."
UNINSTALLER

chmod +x "$APP_BUNDLE/Contents/Resources/uninstall-daemon.sh"

echo "=== Creating DMG (drag-and-drop) ==="
rm -f "$DMG_PATH"

# Create temporary DMG directory
DMG_DIR="$PACKAGE_DIR/dmg"
mkdir -p "$DMG_DIR"
cp -R "$APP_BUNDLE" "$DMG_DIR/"

# Create symlink to /Applications for drag-install
ln -s /Applications "$DMG_DIR/Applications"

# Create DMG
hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$DMG_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

echo ""
echo "=== Package complete ==="
echo "DMG: $DMG_PATH"
echo "Size: $(du -h "$DMG_PATH" | cut -f1)"
echo ""
echo "To install:"
echo "  1. Open $DMG_PATH"
echo "  2. Drag WattsUp.app to Applications"
echo "  3. Launch WattsUp from Applications"
echo "  4. In Settings, click 'Install Daemon' to enable background monitoring"
echo ""
echo "The daemon will be installed from within the app with administrator privileges."
