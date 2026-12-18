#!/bin/bash
# 1600x900 (and the other scaled modes) for the V14 G4 AMN's panel (CMN N140HCA-EAC, dae/14d4): installs the display
# override that makes macOS ask the driver for them. Needs features.sh on dalscale (kext 0149). macOS' own list is still
# asked for after these sizes. Another panel needs a file of its own: vendor and product ID in hex as the folder and file
# name (ioreg -lw0 | grep -E 'DisplayVendorID|DisplayProductID' gives them in decimal).
# Run:   sudo bash install-override.sh          Undo:  sudo bash install-override.sh --undo       then restart
set -euo pipefail
O=${OVERRIDES:-/Library/Displays/Contents/Resources/Overrides}; F=DisplayVendorID-dae/DisplayProductID-14d4; SRC=$(cd "$(dirname "$0")" && pwd)/DisplayProductID-14d4
[ -n "${OVERRIDES:-}" ] || [ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
if [ "${1:-}" = --undo ]; then
  [ -f "$O/$F" ] || { echo "not installed"; exit 0; }
  rm "$O/$F"; rmdir "$O/DisplayVendorID-dae" 2>/dev/null || true
  [ -f "$O/$F.before" ] && mv "$O/$F.before" "$O/$F" && echo "the file from before is back"
  echo "Removed. Restart."; exit 0
fi
plutil -lint "$SRC" >/dev/null
mkdir -p "$O/DisplayVendorID-dae"
[ ! -f "$O/$F" ] || cmp -s "$SRC" "$O/$F" || [ -f "$O/$F.before" ] || cp "$O/$F" "$O/$F.before"
cp "$SRC" "$O/$F"; chmod 755 "$O/DisplayVendorID-dae"; chmod 644 "$O/$F"
[ -n "${OVERRIDES:-}" ] || chown -R root:wheel "$O/DisplayVendorID-dae"
cmp "$SRC" "$O/$F" && echo "Installed $O/$F. Restart."
