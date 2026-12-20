#!/bin/bash
# Installer for the Radeon 610M driver (RembrandtGfx) on macOS Sequoia 15.8.1 or Tahoe 26 with OpenCore.
#
# With no options it only CHECKS: detects the GPU, its path, the video BIOS and the OpenCore EFI,
# assembles everything in a temporary folder and shows what would change. Writes nothing to the EFI.
#
#   bash install-610m.sh                 check (nothing is written)
#   bash install-610m.sh --apply         back up the EFI and install
#   bash install-610m.sh --undo          restore EFI/OC from the newest backup
#   bash install-610m.sh --update        driver already installed: back up the EFI and replace only
#                                        RembrandtGfx.kext (config.plist, GPU properties and boot-args
#                                        stay as they are; no GPU detection or VFCT needed)
#
# Options (for when automatic detection is not enough):
#   --kext FILE       RembrandtGfx.kext or the release .zip (default: the kext next to this script,
#                     otherwise download the latest release and verify it against SHA256SUMS)
#   --vfct FILE       copy of the ACPI VFCT table (from /sys/firmware/acpi/tables/VFCT on a Linux
#                     booted from USB), if macOS does not publish it
#   --gpu-path PATH   GPU path for OpenCore, e.g. 'PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)'
#   --vram-mb N       video memory reserved by the BIOS (UMA), in MB (default 2048)
#   --efi DISK        EFI partition to use, e.g. disk0s1 (default: the one OpenCore booted from)
set -euo pipefail

REPO=hatsn71/hackintosh-radeon-610m
LILU_URL=https://github.com/acidanthera/Lilu/releases/download/1.7.2/Lilu-1.7.2-RELEASE.zip
OCGUID=4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102
HERE=$(cd "$(dirname "$0")" && pwd)
PY=$HERE/radeon610m.py
BACKUPS=$HOME/Radeon610M-backup

MODE=check; KEXT=; VFCT=; GPU=; VRAM=2048; EFIDISK=
while [ $# -gt 0 ]; do
  case "$1" in
    --apply) MODE=apply ;;
    --undo) MODE=undo ;;
    --update) MODE=update ;;
    --kext) KEXT=$2; shift ;;
    --vfct) VFCT=$2; shift ;;
    --gpu-path) GPU=$2; shift ;;
    --vram-mb) VRAM=$2; shift ;;
    --efi) EFIDISK=$2; shift ;;
    -h|--help) sed -n '2,23p' "$0"; exit 0 ;;
    *) echo "unknown option: $1 (see --help)"; exit 2 ;;
  esac
  shift
done

step() { printf '\n== %s\n' "$*"; }
ok() { printf '   ok  %s\n' "$*"; }
warn() { printf '   WARNING  %s\n' "$*"; }
stop() { printf '\nSTOPPED: %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = Darwin ] || stop "this installer runs on macOS, on the machine with the Radeon 610M."
command -v python3 >/dev/null && python3 -c 1 2>/dev/null || stop "python3 is missing. Install Apple's command line tools with: xcode-select --install"
W=$(mktemp -d /tmp/radeon610m.XXXXXX)
MP=; MOUNTED=
cleanup() { [ -n "$MOUNTED" ] && diskutil unmount "$MP" >/dev/null 2>&1 || true; rm -rf "$W"; }
trap cleanup EXIT

# ---------------------------------------------------------------- EFI
mount_efi() {
  step "OpenCore EFI partition"
  if [ -z "$EFIDISK" ]; then
    BP=$(nvram "$OCGUID:boot-path" 2>/dev/null | cut -f2- || true)
    UUID=$(printf '%s' "$BP" | grep -Eio 'GPT,[0-9A-F-]{36}' | head -1 | cut -c5- || true)
    [ -n "$UUID" ] || stop "could not find the partition OpenCore booted from (boot-path variable). Pass --efi diskXsY (see: diskutil list)."
    EFIDISK=$UUID
  fi
  INFO=$(diskutil info "$EFIDISK") || stop "diskutil does not recognize '$EFIDISK'."
  DEV=$(printf '%s\n' "$INFO" | sed -n 's/^ *Device Identifier: *//p')
  PUUID=$(printf '%s\n' "$INFO" | sed -n 's/^ *Disk \/ Partition UUID: *//p')
  printf '%s\n' "$INFO" | grep -Eq 'Partition Type: +EFI' || stop "$DEV is not an EFI partition."
  if printf '%s\n' "$INFO" | grep -Eq '(Removable Media|Device Location): +(Removable|External)'; then
    warn "$DEV is on an external/removable disk (USB stick?). The driver will be installed ON IT."
  fi
  MP=$(printf '%s\n' "$INFO" | sed -n 's/^ *Mount Point: *//p')
  if [ -z "$MP" ]; then
    echo "   mounting $DEV (asks for the administrator password)"
    sudo diskutil mount "$DEV" >/dev/null || stop "could not mount $DEV."
    MOUNTED=1
    MP=$(diskutil info "$DEV" | sed -n 's/^ *Mount Point: *//p')
  fi
  OC=$MP/EFI/OC
  [ -f "$OC/config.plist" ] || stop "there is no EFI/OC/config.plist on $DEV ($MP)."
  ok "$DEV mounted at $MP, OpenCore in EFI/OC"
}

# ---------------------------------------------------------------- kext
resolve_kext() {
  step "Driver (RembrandtGfx.kext)"
  if [ -z "$KEXT" ] && [ -d "$HERE/../RembrandtGfx.kext" ]; then KEXT=$HERE/../RembrandtGfx.kext; fi
  if [ -z "$KEXT" ]; then
    echo "   downloading the latest release from github.com/$REPO"
    curl -fsSL -o "$W/SHA256SUMS" "https://github.com/$REPO/releases/latest/download/SHA256SUMS" || stop "could not download the release SHA256SUMS."
    ZIP=$(awk '$2 ~ /^RembrandtGfx-.*\.zip$/ {print $2; exit}' "$W/SHA256SUMS")
    [ -n "$ZIP" ] || stop "release SHA256SUMS has no kext .zip."
    curl -fsSL -o "$W/$ZIP" "https://github.com/$REPO/releases/latest/download/$ZIP" || stop "could not download $ZIP."
    (cd "$W" && grep " $ZIP\$" SHA256SUMS | shasum -a 256 -c - >/dev/null) || stop "the downloaded $ZIP does not match SHA256SUMS."
    ok "$ZIP downloaded and verified"
    KEXT=$W/$ZIP
  fi
  case "$KEXT" in
    *.zip) mkdir -p "$W/kext"; ditto -x -k "$KEXT" "$W/kext"; KEXT=$W/kext/RembrandtGfx.kext ;;
  esac
  [ -f "$KEXT/Contents/MacOS/RembrandtGfx" ] || stop "$KEXT is not a RembrandtGfx.kext."
  ok "kext: $KEXT ($(shasum -a 256 "$KEXT/Contents/MacOS/RembrandtGfx" | cut -c1-16)…)"
}

# Hardware video (kext 0072+, on by default): on a Mac model whose board-id AppleGVA does not pair with
# an AMD GPU (MacBookPro16,2 and most SMBIOS), apps use the AMD decoder/encoder only with this
# preference. Written for all users (/Library/Preferences), as the test laptop runs it since 2026-12-16.
gva_pref() {
  local P=/Library/Preferences/com.apple.AppleGVA
  if [ "$(defaults read "$P" gvaForceAMDKE 2>/dev/null)" = 1 ]; then ok "AppleGVA gvaForceAMDKE already on (hardware video for apps)"; return; fi
  sudo defaults write "$P" gvaForceAMDKE -bool YES && ok "AppleGVA gvaForceAMDKE on for all users (hardware video for apps; undo: sudo defaults delete $P gvaForceAMDKE)" ||
    warn "could not write $P; hardware video stays in software for apps until: sudo defaults write $P gvaForceAMDKE -bool YES"
}

kext_label() {  # "kext patch 00NN" / "0NNN" of a kext's binary
  local l; l=$(strings "$1/Contents/MacOS/RembrandtGfx" 2>/dev/null | grep -Eo 'kext patch 0*[0-9]+[a-z]?' | head -1 || true)
  echo "${l:-unknown label}"
}

# ---------------------------------------------------------------- undo
if [ "$MODE" = undo ]; then
  LAST=$(ls -1d "$BACKUPS"/*/ 2>/dev/null | sort | tail -1 || true)
  [ -n "$LAST" ] && [ -f "$LAST/EFI/OC/config.plist" ] || stop "there is no backup in $BACKUPS."
  # the partition is stored by UUID: when booting from USB, the internal disk number may change
  # (efi-disco is the file name used by older versions of this installer)
  for f in efi-disk efi-disco; do
    if [ -z "$EFIDISK" ] && [ -f "$LAST/$f" ]; then EFIDISK=$(cat "$LAST/$f"); fi
  done
  mount_efi
  echo "   will restore EFI/OC from: $LAST"
  printf '   Type YES to continue: '; read -r R; [ "$R" = YES ] || stop "cancelled."
  sudo rm -rf "$OC" && sudo ditto "$LAST/EFI/OC" "$OC"
  ok "EFI/OC restored. Restart the computer."
  exit 0
fi

# ---------------------------------------------------------------- machine
step "Machine"
VER=$(sw_vers -productVersion)
case "$VER" in
  15.8.1) ok "macOS $VER (measured on the 610M)" ;;
  26.*)
    ok "macOS $VER (Tahoe: binaries checked on 26.7.3, not yet tested on the 610M)"
    echo "   checking this macOS's Apple binaries (takes ~30 s)"
    python3 -I "$HERE/check-binaries.py" | sed 's/^/   /' && R=0 || R=$?
    [ "$R" = 0 ] || stop "this macOS's Apple binaries lack what the driver uses (see FAIL above)."
    ;;
  *) warn "macOS $VER: the driver is made for macOS 15.8.1 and Tahoe 26. If it does not boot, the way back is --undo or the USB stick." ;;
esac

# ---------------------------------------------------------------- update
if [ "$MODE" = update ]; then
  resolve_kext
  mount_efi
  step "Update"
  python3 -I - "$OC/config.plist" <<'PY' || stop "the driver is not installed in this EFI (see above). Use --apply for a first installation."
import plistlib, sys
c = plistlib.load(open(sys.argv[1], 'rb'))
ka = c.get('Kernel', {}).get('Add', [])
if not any(e.get('BundlePath') == 'RembrandtGfx.kext' and e.get('Enabled') for e in ka):
    sys.exit('   config.plist has no enabled RembrandtGfx.kext in Kernel > Add')
PY
  [ -f "$OC/Kexts/RembrandtGfx.kext/Contents/MacOS/RembrandtGfx" ] || stop "EFI/OC/Kexts has no RembrandtGfx.kext. Use --apply for a first installation."
  echo "   installed: $(kext_label "$OC/Kexts/RembrandtGfx.kext"), sha256 $(shasum -a 256 "$OC/Kexts/RembrandtGfx.kext/Contents/MacOS/RembrandtGfx" | cut -c1-16)…"
  echo "   new:       $(kext_label "$KEXT"), sha256 $(shasum -a 256 "$KEXT/Contents/MacOS/RembrandtGfx" | cut -c1-16)…"
  if cmp -s "$KEXT/Contents/MacOS/RembrandtGfx" "$OC/Kexts/RembrandtGfx.kext/Contents/MacOS/RembrandtGfx"; then
    ok "the same kext is already installed, nothing to do"; exit 0
  fi
  DATE=$(date +%Y%m%d-%H%M%S)
  B=$BACKUPS/$DATE
  echo "   1. back up the whole EFI to $B"
  echo "   2. replace EFI/OC/Kexts/RembrandtGfx.kext (config.plist is not changed)"
  printf '   Type YES to continue: '; read -r R; [ "$R" = YES ] || stop "cancelled. Nothing was written."
  mkdir -p "$B"
  ditto "$MP/EFI" "$B/EFI"
  printf '%s\n' "${PUUID:-$DEV}" > "$B/efi-disk"
  [ -f "$B/EFI/OC/config.plist" ] && cmp -s "$B/EFI/OC/config.plist" "$OC/config.plist" || stop "the backup does not match. Nothing was written."
  ok "backup in $B"
  sudo rm -rf "$OC/Kexts/RembrandtGfx.kext"
  sudo ditto "$KEXT" "$OC/Kexts/RembrandtGfx.kext"
  cmp -s "$KEXT/Contents/MacOS/RembrandtGfx" "$OC/Kexts/RembrandtGfx.kext/Contents/MacOS/RembrandtGfx" || stop "the copied kext does not match. Run: bash $0 --undo"
  ok "RembrandtGfx.kext replaced ($(kext_label "$OC/Kexts/RembrandtGfx.kext"))"
  gva_pref
  cat <<END

Done. Restart the computer.
- If it does not boot: boot from the installation USB stick (or another EFI) and run
    bash $0 --undo
  The backup is in $B
END
  exit 0
fi

python3 -I "$PY" detect --save-vfct "$W/VFCT.bin" --path-out "$W/gpu-path" | sed 's/^/   /' || true
if [ -z "$GPU" ]; then
  [ -s "$W/gpu-path" ] || stop "could not build the GPU path. Pass --gpu-path (the guide explains how to find it)."
  GPU=$(cat "$W/gpu-path")
fi
ok "GPU path: $GPU"
if [ -n "$VFCT" ]; then cp "$VFCT" "$W/VFCT.bin"; fi
[ -s "$W/VFCT.bin" ] || stop "the VFCT table (video BIOS) is missing. Pass --vfct FILE (the guide explains how to get it)."

# ---------------------------------------------------------------- ROM
step "Video BIOS for the driver"
python3 -I "$PY" rom "$W/VFCT.bin" "$W/610m-73ff-aug.rom" --vram-mb "$VRAM" | sed 's/^/   /'

resolve_kext

# ---------------------------------------------------------------- EFI and config
mount_efi
cp "$OC/config.plist" "$W/config.plist"
LILU=yes
[ -d "$OC/Kexts/Lilu.kext" ] || LILU=no
if [ $LILU = no ]; then
  warn "Lilu.kext is not in EFI/OC/Kexts; the official Lilu 1.7.2 will be installed."
  python3 -I - "$W/config.plist" <<'PY'
import plistlib, sys
p = sys.argv[1]; c = plistlib.load(open(p, 'rb'))
ka = c.setdefault('Kernel', {}).setdefault('Add', [])
if not any(e.get('BundlePath') == 'Lilu.kext' for e in ka):
    ka.insert(0, {'Arch': 'Any', 'BundlePath': 'Lilu.kext', 'Comment': 'Lilu', 'Enabled': True,
                  'ExecutablePath': 'Contents/MacOS/Lilu', 'MaxKernel': '', 'MinKernel': '', 'PlistPath': 'Contents/Info.plist'})
for e in ka:
    if e.get('BundlePath') == 'Lilu.kext': e['Enabled'] = True
plistlib.dump(c, open(p, 'wb'))
PY
fi
step "Changes to config.plist"
python3 -I "$PY" config "$W/config.plist" --rom "$W/610m-73ff-aug.rom" --gpu-path "$GPU" --dry-run | sed 's/^/  /'

if [ "$MODE" = check ]; then
  printf '\nCheck finished. Nothing was written to the EFI.\nTo install, run the same command with --apply.\n'
  exit 0
fi

# ---------------------------------------------------------------- apply
step "Installation"
DATE=$(date +%Y%m%d-%H%M%S)
B=$BACKUPS/$DATE
echo "   1. back up the whole EFI to $B"
echo "   2. copy RembrandtGfx.kext$( [ $LILU = no ] && printf ' and Lilu.kext') to EFI/OC/Kexts"
echo "   3. write config.plist with the changes above"
printf '   Type YES to continue: '; read -r R; [ "$R" = YES ] || stop "cancelled. Nothing was written."
mkdir -p "$B"
ditto "$MP/EFI" "$B/EFI"
printf '%s\n' "${PUUID:-$DEV}" > "$B/efi-disk"
[ -f "$B/EFI/OC/config.plist" ] && cmp -s "$B/EFI/OC/config.plist" "$OC/config.plist" || stop "the backup does not match. Nothing was written."
ok "backup in $B"
if [ $LILU = no ]; then
  curl -fsSL -o "$W/lilu.zip" "$LILU_URL" || stop "could not download Lilu."
  mkdir -p "$W/lilu" && ditto -x -k "$W/lilu.zip" "$W/lilu"
  sudo ditto "$W/lilu/Lilu.kext" "$OC/Kexts/Lilu.kext"
  ok "Lilu 1.7.2 installed"
fi
sudo rm -rf "$OC/Kexts/RembrandtGfx.kext"
sudo ditto "$KEXT" "$OC/Kexts/RembrandtGfx.kext"
ok "RembrandtGfx.kext installed"
python3 -I "$PY" config "$W/config.plist" --rom "$W/610m-73ff-aug.rom" --gpu-path "$GPU" | tail -1 | sed 's/^/   /'
sudo cp "$W/config.plist" "$OC/config.plist"
cmp -s "$W/config.plist" "$OC/config.plist" || stop "the written config.plist does not match. Run: bash $0 --undo"
ok "config.plist written"
gva_pref
cat <<END

Done. Restart the computer.
- When it is back, run:  bash $HERE/check-610m.sh
- If it does not boot: boot from the installation USB stick (or another EFI) and run
    bash $0 --undo
  The backup is in $B
END
