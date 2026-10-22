#!/bin/bash
# setup-daemon.sh — Build and install wattsup-daemon as a launchd service.
#
# This script:
#   1. Builds the daemon with `swift build -c release`
#   2. Copies the binary to /usr/local/bin/wattsup-daemon
#   3. Installs a launchd plist to run it at boot with root privileges
#   4. Loads the service
#
# Must be run with sudo.

set -euo pipefail

BINARY_NAME="wattsup-daemon"
INSTALL_DIR="/usr/local/bin"
PLIST_NAME="com.wattsup.daemon"
PLIST_DEST="/Library/LaunchDaemons/${PLIST_NAME}.plist"
DATA_DIR="/Library/Application Support/WattsUp"
INTERVAL="${INTERVAL:-5}"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

if [[ $EUID -ne 0 ]]; then
    echo "ERROR: Must be run as root (sudo)."
    exit 1
fi

echo "=== Building ${BINARY_NAME} (release) ==="
cd "$PROJECT_DIR"
swift build -c release

BUILT_BINARY=".build/release/${BINARY_NAME}"
if [[ ! -f "$BUILT_BINARY" ]]; then
    echo "ERROR: Build succeeded but binary not found at ${BUILT_BINARY}"
    exit 1
fi

echo "=== Installing binary to ${INSTALL_DIR}/${BINARY_NAME} ==="
mkdir -p "$INSTALL_DIR"
cp "$BUILT_BINARY" "${INSTALL_DIR}/${BINARY_NAME}"
chmod 755 "${INSTALL_DIR}/${BINARY_NAME}"

echo "=== Creating data directory: ${DATA_DIR} ==="
mkdir -p "$DATA_DIR"
chmod 755 "$DATA_DIR"

echo "=== Installing launchd plist ==="
cat > "${PLIST_DEST}" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${PLIST_NAME}</string>

    <key>ProgramArguments</key>
    <array>
        <string>${INSTALL_DIR}/${BINARY_NAME}</string>
        <string>--interval</string>
        <string>${INTERVAL}</string>
        <string>--data-dir</string>
        <string>${DATA_DIR}</string>
    </array>

    <key>RunAtLoad</key>
    <true/>

    <key>KeepAlive</key>
    <true/>

    <key>StandardOutPath</key>
    <string>${DATA_DIR}/daemon.log</string>

    <key>StandardErrorPath</key>
    <string>${DATA_DIR}/daemon.err.log</string>

    <key>WorkingDirectory</key>
    <string>${DATA_DIR}</string>
</dict>
</plist>
PLIST

chmod 644 "${PLIST_DEST}"
chown root:wheel "${PLIST_DEST}"

echo "=== Loading service ==="
# Unload first if already loaded (ignore errors)
launchctl bootout system "${PLIST_NAME}" 2>/dev/null || true
launchctl bootstrap system "${PLIST_DEST}"

echo ""
echo "=== Done ==="
echo "Daemon is running. Check status:"
echo "  launchctl print system/${PLIST_NAME}"
echo "  tail -f '${DATA_DIR}/daemon.log'"
echo ""
echo "To stop:  sudo launchctl bootout system/${PLIST_NAME}"
echo "To start: sudo launchctl bootstrap system ${PLIST_DEST}"
