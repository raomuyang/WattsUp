#!/bin/bash
# build.sh — Build all WattsUp targets
set -euo pipefail

cd "$(dirname "$0")"

echo "=== Cleaning ==="
swift package clean

echo "=== Building (release) ==="
swift build -c release

echo ""
echo "=== Build complete ==="
echo "  daemon:  .build/release/wattsup-daemon  ($(du -h .build/release/wattsup-daemon | cut -f1))"
echo "  app:     .build/release/WattsUp         ($(du -h .build/release/WattsUp | cut -f1))"
echo "  widget:  .build/release/WattsUpWidget   ($(du -h .build/release/WattsUpWidget | cut -f1))"
echo ""
echo "Quick start:"
echo "  sudo .build/release/wattsup-daemon --debug --interval 3   # test daemon"
echo "  .build/release/WattsUp                                    # launch menu bar app"
