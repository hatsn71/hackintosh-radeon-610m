#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Part of the Radeon 610M macOS port by Roger Luft: https://github.com/RLuf/hackintosh-radeon-610m-sequoia
# Puts build/KrispAMD.kext in the EFI this Mac booted from, after a backup of the EFI folder. Asks for the
# administrator password to mount and write the partition. A second run replaces the kext.
#   bash install-efi.sh [EFI_ROOT]    EFI_ROOT: work on a folder instead (a copy, for a test)
set -euo pipefail
cd "$(dirname "$0")"
PB=/usr/libexec/PlistBuddy
SRC=$PWD/build/KrispAMD.kext
stop() { echo "STOPPED: $*" >&2; exit 1; }
[ -f "$SRC/Contents/MacOS/KrispAMD" ] || stop "no build/KrispAMD.kext, run make first."

TMP=$(mktemp -d); MOUNTED=
cleanup() { rm -rf "$TMP"; [ -z "$MOUNTED" ] || sudo diskutil unmount "$MP" || true; }
trap cleanup EXIT
if [ $# -gt 0 ]; then
	MP=$1; SUDO=
else
	SUDO=sudo
	UUID=$(nvram 4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102:boot-path | grep -Eio 'GPT,[0-9A-F-]{36}' | cut -c5-)
	diskutil info "$UUID" | grep -Eq 'Partition Type: +EFI' || stop "$UUID is not an EFI partition."
	mp() { diskutil info "$UUID" | sed -n 's/^ *Mount Point: *//p'; }
	MP=$(mp)
	if [ -z "$MP" ]; then sudo diskutil mount "$UUID"; MOUNTED=1; MP=$(mp); fi
fi
OC=$MP/EFI/OC
[ -f "$OC/config.plist" ] && [ -d "$OC/Kexts/Lilu.kext" ] || stop "no OpenCore with Lilu in $MP."

B=$HOME/Radeon610M-backup/krispamd-$(date +%Y%m%d-%H%M%S)
mkdir -p "$B"
cp -R "$MP/EFI" "$B/"
diff -r "$MP/EFI" "$B/EFI" >/dev/null || stop "the backup differs from the EFI, nothing written."
echo "backup: $B/EFI"

NEW=$TMP/config.plist
cp "$OC/config.plist" "$NEW"
LILU=; MINE=; i=0
while P=$("$PB" -c "Print :Kernel:Add:$i:BundlePath" "$NEW" 2>/dev/null); do
	[ "$P" = Lilu.kext ] && LILU=$i
	[ "$P" = KrispAMD.kext ] && MINE=$i
	i=$((i + 1))
done
[ -n "$LILU" ] || stop "Lilu.kext is not in Kernel > Add."
if [ -z "$MINE" ]; then
	A=":Kernel:Add:$((LILU + 1))"
	"$PB" -c "Add $A dict" -c "Add $A:Arch string x86_64" -c "Add $A:BundlePath string KrispAMD.kext" \
		-c "Add $A:Comment string KrispAMD, Discord Krisp on AMD" -c "Add $A:Enabled bool true" \
		-c "Add $A:ExecutablePath string Contents/MacOS/KrispAMD" -c "Add $A:MaxKernel string" \
		-c "Add $A:MinKernel string 24.0.0" -c "Add $A:PlistPath string Contents/Info.plist" "$NEW"
	# The way back from macOS Recovery, on the EFI itself.
	$SUDO cp "$OC/config.plist" "$OC/config-before-krispamd.plist"
	cmp "$OC/config.plist" "$OC/config-before-krispamd.plist" || stop "no room on the EFI? config.plist is unchanged."
fi
plutil -lint "$NEW" >/dev/null || stop "the edited config.plist does not parse, config.plist is unchanged."

# The kext first, the config that loads it last.
$SUDO rm -rf "$OC/Kexts/KrispAMD.kext"
$SUDO cp -R -X "$SRC" "$OC/Kexts/"
diff -r "$SRC" "$OC/Kexts/KrispAMD.kext" || stop "the kext was not copied completely; restore $B/EFI."
$SUDO cp -X "$NEW" "$OC/config.plist"
cmp "$NEW" "$OC/config.plist" || stop "config.plist was not written completely! Restore $B/EFI/OC/config.plist."
sync
echo "installed: KrispAMD $("$PB" -c 'Print :CFBundleVersion' "$SRC/Contents/Info.plist") in $OC. Restart when you are ready."
