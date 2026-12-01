#!/bin/bash
# Build the collector and install it as a launchd service.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR/.."
swift build -c release --product wattsup-daemon
if [[ $EUID -eq 0 ]]; then
    /bin/bash "$SCRIPT_DIR/manage-daemon.sh" install "$PWD/.build/release/wattsup-daemon" "${INTERVAL:-5}"
else
    /usr/bin/sudo /bin/bash "$SCRIPT_DIR/manage-daemon.sh" install "$PWD/.build/release/wattsup-daemon" "${INTERVAL:-5}"
fi
launchctl print system/com.wattsup.daemon
