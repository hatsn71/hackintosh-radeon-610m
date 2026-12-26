#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 Roger Luft <https://github.com/RLuf>
# Part of the Radeon 610M macOS port: https://github.com/RLuf/hackintosh-radeon-610m-sequoia
#
# Changed by hatsn71 (2026-12-26): --update, macOS Tahoe 26, this repository's releases, the AppleGVA preference.
#
# Installer for the Radeon 610M driver (RembrandtGfx) on macOS Sequoia and Tahoe 26 with OpenCore.
#
# One command installs:   bash install-610m.sh --apply
# It finds the graphics card, the OpenCore EFI partition and the video BIOS by itself, shows what will
# change, asks once (YES), backs up the EFI twice, installs, and offers to restart. At the first login
# after the restart the check runs by itself and opens its report on the screen.
#
# With no options it only CHECKS: the same steps, in a temporary folder, and nothing is written to the EFI.
# If python3 is missing, it asks macOS for Apple's command line tools and waits for them.
# A card with no driver here (see gpus.json) is refused before anything is written.
#
#   bash install-610m.sh                 check (nothing is written)
#   bash install-610m.sh --apply         back up the EFI (twice: home folder and EFI partition), install,
#                                        leave the check to run at the next login and offer to restart
#   bash install-610m.sh --update        driver already installed: back up the EFI and replace only
#                                        RembrandtGfx.kext (config.plist and boot-args stay as they are)
#   bash install-610m.sh --check         post-boot check now (the same as check-610m.sh)
#   bash install-610m.sh --undo          restore EFI/OC as it was before the driver (home backup, or the EFI copy)
#
# Options (for when automatic detection is not enough):
#   --kext FILE       RembrandtGfx.kext or the release .zip (default: the kext next to this script,
#                     otherwise downloads the latest release and verifies SHA256SUMS)
#   --vfct FILE       copy of the ACPI VFCT table (from /sys/firmware/acpi/tables/VFCT on a Linux
#                     booted from a USB stick). When macOS does not publish the table, a file named
#                     VFCT*.bin or VFCT*.aml is looked for in ~/Radeon610M-backup, next to this script,
#                     in Downloads, on the EFI partition and on the mounted disks
#   --gpu-path PATH   GPU path in OpenCore, e.g. 'PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)'
#   --vram-mb N       video memory reserved by the BIOS (UMA), in MB (default 2048)
#   --efi DISK        EFI partition to use, e.g. disk0s1 (default: the one OpenCore booted from; when
#                     OpenCore does not say, the EFI partition of this Mac that has EFI/OC/config.plist)
#   --power           also install MendocinoPowerManagement.kext (CPU idle C1/C2 for the Ryzen 5 7520U,
#                     Mendocino family 17h model A0h; macOS 15.6 to 15.8, Darwin 24.6.0).
#                     On Tahoe use power-mendocino.sh
#   --unverified-revision   with --apply: go on with a 610M whose PCI revision has no boot on record
#   --hooks-check FILE      tool that checks the driver's hooks on this macOS; run when the macOS
#                           build is not on record for the card (default: confere-ganchos.py, if present;
#                           check-binaries.py on macOS 26)
#   --no-auto-check         with --apply: do not leave the check to run by itself at the next login
set -euo pipefail

REPO=hatsn71/hackintosh-radeon-610m
LILU_URL=https://github.com/acidanthera/Lilu/releases/download/1.7.2/Lilu-1.7.2-RELEASE.zip
OCGUID=4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102
HERE=$(cd "$(dirname "$0")" && pwd)
PY=$HERE/radeon610m.py
ESPCOPY=OC-backup-610m   # second copy of EFI/OC, inside the EFI partition: restorable from any system
AGENT=io.github.rluf.radeon610m.check   # the LaunchAgent that runs the check once after the restart

MODE=check; KEXT=; VFCT=; GPU=; VRAM=2048; EFIDISK=; POWER=no; PMKEXT=; UNVERIFIED=no; HOOKS=; ASKED=no; AUTOCHECK=yes
while [ $# -gt 0 ]; do
  case "$1" in
    --apply|--aplicar) MODE=apply ;;
    --undo|--desfazer) MODE=undo ;;
    --check) MODE=postcheck ;;
    --update) MODE=update ;;
    --unverified-revision) UNVERIFIED=yes ;;
    --no-auto-check) AUTOCHECK=no ;;
    --hooks-check) HOOKS=$2; ASKED=yes; shift ;;
    --kext) KEXT=$2; ASKED=yes; shift ;;
    --vfct) VFCT=$2; ASKED=yes; shift ;;
    --gpu-path) GPU=$2; ASKED=yes; shift ;;
    --vram-mb) VRAM=$2; shift ;;
    --efi) EFIDISK=$2; shift ;;
    --power) POWER=yes ;;
    -h|--help) sed -n '6,45p' "$0"; exit 0 ;;
    *) echo "unknown option: $1 (see --help)"; exit 2 ;;
  esac
  shift
done

step() { printf '\n== %s\n' "$*"; }
ok() { printf '   ok  %s\n' "$*"; }
warn() { printf '   WARNING  %s\n' "$*"; }
stop() { printf '\nSTOPPED: %s\n' "$*" >&2; exit 1; }
refuse() { printf '\nREFUSED: %s\nNothing was written.\n' "$*" >&2; exit 3; }
boot_time() { sysctl -n kern.boottime 2>/dev/null | sed -n 's/^[^0-9]*sec = \([0-9]*\).*/\1/p'; }
record() { sed -n "s/^$1=//p" "$RECORD" 2>/dev/null | tail -1; }

[ "$(uname -s)" = Darwin ] || stop "this installer runs on macOS, on the machine that has the Radeon 610M."

# Run as root (a "sudo -s" or "sudo su" shell), the home folder would be root's: the backups, the record and
# the check after the restart belong to the person at the Mac, so they go to that person's home folder.
RUSER=; RHOME=$HOME
if [ "$(id -u)" = 0 ]; then
  RUSER=${SUDO_USER:-}
  [ -n "$RUSER" ] && [ "$RUSER" != root ] || RUSER=$(stat -f %Su /dev/console 2>/dev/null || true)
  H=
  case "$RUSER" in ""|root|*[!A-Za-z0-9._-]*) RUSER= ;; esac
  [ -z "$RUSER" ] || H=$(dscl . -read "/Users/$RUSER" NFSHomeDirectory 2>/dev/null | sed -n 's/^NFSHomeDirectory: *//p' || true)
  if [ -n "$H" ] && [ -d "$H" ]; then RHOME=$H; else RUSER=; fi
fi
BACKUPS=$RHOME/Radeon610M-backup
RECORD=$BACKUPS/last-install
AGENTFILE=$RHOME/Library/LaunchAgents/$AGENT.plist
own() { [ -z "$RUSER" ] || chown -R "$RUSER" "$@" 2>/dev/null || true; }

W=$(mktemp -d /tmp/radeon610m.XXXXXX)
MP=; OC=; UNMOUNT=
cleanup() { local d; for d in $UNMOUNT; do diskutil unmount "$d" >/dev/null 2>&1 || true; done; UNMOUNT=; rm -rf "$W"; }
trap cleanup EXIT
mount_point() { diskutil info "$1" 2>/dev/null | sed -n 's/^ *Mount Point: *//p'; }

# ---------------------------------------------------------------- EFI
# OpenCore says which partition it started from only when its configuration exposes the boot-path variable.
# Without it: every EFI partition of this Mac is opened and the one that holds EFI/OC/config.plist is taken.
# With more than one, the one on the disk this macOS runs from; if that does not settle it, the list is shown.
find_efi() {
  local p m found="" n=0 mine pick=""
  echo "   OpenCore did not leave the name of the partition it started from: looking at the EFI partitions of this Mac"
  for p in $(diskutil list 2>/dev/null | awk '$2 == "EFI" && $NF ~ /^disk[0-9]+s[0-9]+$/ {print $NF}'); do
    m=$(mount_point "$p")
    if [ -z "$m" ]; then
      echo "   opening $p (macOS may ask for your password)"
      sudo diskutil mount "$p" >/dev/null 2>&1 || { echo "   $p: could not be opened"; continue; }
      UNMOUNT="$UNMOUNT $p"; m=$(mount_point "$p")
    fi
    if [ -n "$m" ] && [ -f "$m/EFI/OC/config.plist" ]; then found="$found $p"; n=$((n + 1)); echo "   $p: OpenCore is here (EFI/OC/config.plist)"
    else echo "   $p: no OpenCore"; fi
  done
  [ $n -gt 0 ] || stop "no EFI partition of this Mac has OpenCore (EFI/OC/config.plist). If OpenCore is on a USB stick, plug it in and run this command again."
  if [ $n -gt 1 ]; then
    mine=$(diskutil info / 2>/dev/null | sed -n 's/^ *APFS Physical Store: *//p' | head -1 | sed 's/s[0-9]*$//')
    for p in $found; do [ -z "$mine" ] || [ "${p%s*}" != "$mine" ] || pick="$pick $p"; done
    set -- $pick
    [ $# -eq 1 ] || stop "more than one EFI partition has OpenCore:$found. Run this command again saying which one this Mac starts from, e.g.: --efi $(set -- $found; echo "$1")"
    found=$1
    warn "more than one EFI partition has OpenCore; using $found, on the same disk as this macOS. For another one: --efi diskXsY"
  fi
  EFIDISK=${found# }
}

mount_efi() {
  [ -z "$OC" ] || return 0
  step "OpenCore EFI partition"
  if [ -z "$EFIDISK" ]; then
    BP=$(nvram "$OCGUID:boot-path" 2>/dev/null | cut -f2- || true)
    UUID=$(printf '%s' "$BP" | grep -Eio 'GPT,[0-9A-F-]{36}' | head -1 | cut -c5- || true)
    if [ -n "$UUID" ]; then EFIDISK=$UUID; else find_efi; fi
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
    UNMOUNT="$UNMOUNT $DEV"
    MP=$(mount_point "$DEV")
  fi
  [ -f "$MP/EFI/OC/config.plist" ] || stop "there is no EFI/OC/config.plist on $DEV ($MP)."
  OC=$MP/EFI/OC
  ok "$DEV mounted at $MP, OpenCore in EFI/OC"
}

# ---------------------------------------------------------------- undo
if [ "$MODE" = undo ]; then
  # the newest backup made before the driver went in: a second --apply backs up an EFI that already has it
  LAST=""
  while IFS= read -r D; do
    [ -f "$D/EFI/OC/config.plist" ] || continue
    [ -n "$LAST" ] || LAST=$D
    if ! grep -q 'RembrandtGfx\.kext' "$D/EFI/OC/config.plist"; then LAST=$D; break; fi
  done < <(ls -1d "$BACKUPS"/*/ 2>/dev/null | sort -r || true)
  if [ -z "$LAST" ] || [ ! -f "$LAST/EFI/OC/config.plist" ]; then
    # no backup in the home folder (another macOS, another user): use the copy inside the EFI partition
    mount_efi
    [ -f "$MP/EFI/$ESPCOPY/config.plist" ] || stop "there is no backup in $BACKUPS and no EFI/$ESPCOPY on $DEV."
    echo "   will restore EFI/OC from the copy inside the EFI partition: EFI/$ESPCOPY"
    printf '   Type YES to continue: '; read -r R; [ "$R" = YES ] || stop "cancelled."
    sudo rm -rf "$MP/EFI/OC.undo" && sudo ditto "$MP/EFI/$ESPCOPY" "$MP/EFI/OC.undo"
    cmp -s "$MP/EFI/$ESPCOPY/config.plist" "$MP/EFI/OC.undo/config.plist" || stop "the copy did not come out equal. EFI/OC was not touched."
    sudo rm -f "$MP/EFI/OC.undo/README-610M.txt"
    sudo rm -rf "$MP/EFI/OC.old" && sudo mv "$OC" "$MP/EFI/OC.old" && sudo mv "$MP/EFI/OC.undo" "$OC" && sudo rm -rf "$MP/EFI/OC.old"
    rm -f "$RECORD" "$AGENTFILE"
    ok "EFI/OC restored. Restart the computer."
    exit 0
  fi
  # the partition is stored by UUID: when booting from a USB stick the internal disk may get another number
  # (efi-disco is the name written by releases up to v0041)
  if [ -z "$EFIDISK" ]; then
    if [ -f "$LAST/efi-disk" ]; then EFIDISK=$(cat "$LAST/efi-disk")
    elif [ -f "$LAST/efi-disco" ]; then EFIDISK=$(cat "$LAST/efi-disco"); fi
  fi
  mount_efi
  echo "   will restore EFI/OC from: $LAST"
  printf '   Type YES to continue: '; read -r R; [ "$R" = YES ] || stop "cancelled."
  sudo rm -rf "$OC" && sudo ditto "$LAST/EFI/OC" "$OC"
  rm -f "$RECORD" "$AGENTFILE"
  ok "EFI/OC restored. Restart the computer."
  exit 0
fi

# ---------------------------------------------------------------- python3
# macOS ships /usr/bin/python3 only as a stub that opens Apple's installer window; the real one comes
# with Apple's command line tools. The stub is not called while the tools are missing.
have_python() {
  local p d
  p=$(command -v python3 2>/dev/null) || return 1
  if [ "$p" = /usr/bin/python3 ]; then
    d=$(xcode-select -p 2>/dev/null) || return 1
    [ -x "$d/usr/bin/python3" ] || return 1
  fi
  python3 -I -c 'import plistlib, struct, argparse' 2>/dev/null
}

# Asks macOS for Apple's command line tools and waits for them. The license is accepted by the user,
# in Apple's own window; nothing is installed without that click.
ensure_python() {
  have_python && return 0
  step "Python 3 (Apple's command line tools)"
  echo "   python3 is not on this macOS yet: it comes with Apple's command line tools."
  local out waited=0 limit=${CLT_WAIT_SECONDS:-7200}
  out=$(xcode-select --install 2>&1) || true
  [ -z "$out" ] || printf '%s\n' "$out" | sed 's/^/   /'
  case "$out" in
    *"install requested"*)
      echo "   Apple's installer window is open (it may be behind this one): click Install and accept the license."
      echo "   This script waits for the download and continues by itself. Ctrl+C stops the wait;"
      echo "   running the same command again picks it up from here." ;;
    *[Aa]"lready installed"*)
      stop "Apple's command line tools are installed, but python3 does not run. See: xcode-select -p; python3 --version" ;;
    *"no UI"*|*"no install could be requested"*)
      stop "Apple's installer needs a window. Run this script in Terminal on the Mac's own screen (not over SSH)." ;;
    *)
      stop "could not ask macOS for Apple's command line tools. Run: xcode-select --install  and then this script again." ;;
  esac
  until have_python; do
    [ "$waited" -lt "$limit" ] || stop "Apple's command line tools did not arrive in $((limit / 60)) minutes. When their installer finishes, run this script again."
    sleep 5; waited=$((waited + 5))
    [ $((waited % 60)) -ne 0 ] || echo "   waiting for Apple's command line tools ($((waited / 60)) min)"
  done
  ok "python3 $(python3 -I -c 'import platform; print(platform.python_version())') ready"
}

# ---------------------------------------------------------------- post-boot check
# --apply leaves a record with the boot it ran in. The first run with no options in a later boot
# (the computer was restarted) is the post-boot check; after that, no options means the plain check again.
post_check() {
  local rc=0
  bash "$HERE/check-610m.sh" || rc=$?
  if [ -f "$RECORD" ] && [ -z "$(record checked)" ]; then
    printf 'checked=%s result=%s\n' "$(date +%Y%m%d-%H%M%S)" "$([ $rc -eq 0 ] && echo ok || echo failed)" >> "$RECORD"
  fi
  [ "$(record boot)" = "$(boot_time)" ] || rm -f "$AGENTFILE"   # checked by hand after the restart: the scheduled one is not needed
  [ $rc -eq 0 ] || printf '\nTo go back to the EFI from before the driver:  bash %s --undo\n' "$0"
  exit $rc
}
if [ "$MODE" = postcheck ]; then post_check; fi
if [ "$MODE" = check ] && [ $ASKED = no ] && [ -f "$RECORD" ] && [ -z "$(record checked)" ]; then
  if [ "$(record boot)" != "$(boot_time)" ]; then
    printf '\nThe driver was installed on %s and the computer has been restarted since: post-boot check.\n\n' "$(record stamp)"
    post_check
  fi
  printf '\nNOTE: the driver was installed on %s and the computer has not been restarted yet.\n      Restart it; the next run of this script checks whether the driver came up.\n' "$(record stamp)"
fi

ensure_python

kext_label() {  # "kext patch 00NN" of a kext's binary
  local l; l=$(strings "$1/Contents/MacOS/RembrandtGfx" 2>/dev/null | grep -Eo 'kext patch [0-9]+[a-z]?( \(Radeon 610M port[^)]*\))?' | head -1 || true)
  echo "${l:-unknown label}"
}

# Hardware video is on by default. On a Mac model whose board-id AppleGVA does not pair with an AMD GPU
# (MacBookPro16,2 and most SMBIOS), apps use the AMD decoder and encoder only with this preference.
gva_pref() {
  local P=/Library/Preferences/com.apple.AppleGVA
  if [ "$(defaults read "$P" gvaForceAMDKE 2>/dev/null)" = 1 ]; then ok "AppleGVA gvaForceAMDKE already on (hardware video for apps)"; return; fi
  sudo defaults write "$P" gvaForceAMDKE -bool YES && ok "AppleGVA gvaForceAMDKE on for all users (hardware video for apps; undo: sudo defaults delete $P gvaForceAMDKE)" ||
    warn "could not write $P; hardware video stays in software for apps until: sudo defaults write $P gvaForceAMDKE -bool YES"
}

# ---------------------------------------------------------------- driver hooks on this macOS
check_hooks() {
  step "Driver hooks on macOS $VER ($BUILD)"
  if [ -z "$HOOKS" ]; then
    for f in "$HERE/confere-ganchos.py" "$HERE/../docs/porte-610m/tools-fzmacinstall/confere-ganchos.py"; do
      if [ -f "$f" ]; then HOOKS=$f; break; fi
    done
    case "$VER" in 26.*) [ -n "$HOOKS" ] || HOOKS=$HERE/check-binaries.py ;; esac
  fi
  if [ -n "$HOOKS" ]; then
    [ -f "$HOOKS" ] || stop "--hooks-check: $HOOKS does not exist."
    HRC=0
    python3 -I "$HOOKS" > "$W/hooks.out" 2>&1 || HRC=$?
    tail -12 "$W/hooks.out" | sed 's/^/   /'
    [ $HRC -eq 0 ] || refuse "the points the driver hooks were not all found on macOS $VER ($BUILD) (output above). The driver would not come up on this build."
    ok "every point the driver hooks exists on this build"
  else
    warn "this build has no measured boot on record for the card. The driver is built from 15.8.1 (24H32) and 26.7.3 (25G342) binaries. If it does not boot, the way back is --undo or the USB stick."
  fi
}

# ---------------------------------------------------------------- kext
resolve_kext() {
  step "Driver (RembrandtGfx.kext)"
  if [ -z "$KEXT" ] && [ -d "$HERE/../RembrandtGfx.kext" ]; then KEXT=$HERE/../RembrandtGfx.kext; fi
  if [ -z "$KEXT" ]; then
    echo "   downloading the latest release from github.com/$REPO"
    curl -fsSL -o "$W/SHA256SUMS" "https://github.com/$REPO/releases/latest/download/SHA256SUMS" || stop "could not download the release SHA256SUMS."
    ZIP=$(awk '$2 ~ /^RembrandtGfx-.*\.zip$/ {print $2; exit}' "$W/SHA256SUMS")
    [ -n "$ZIP" ] || stop "the release SHA256SUMS does not list the kext .zip."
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

# ---------------------------------------------------------------- machine
step "Machine"
VER=$(sw_vers -productVersion); BUILD=$(sw_vers -buildVersion)
ok "macOS $VER ($BUILD)"
if [ "$(id -u)" = 0 ]; then
  if [ -n "$RUSER" ]; then ok "running as root: the backups and the check after the restart go to the home folder of $RUSER ($RHOME)"
  else warn "running as root and the person logged in at this Mac could not be told: the backups go to $BACKUPS"; fi
fi
[ -f "$PY" ] && [ -f "$HERE/gpus.json" ] || stop "radeon610m.py and gpus.json must be in the same folder as this script ($HERE)."

# ---------------------------------------------------------------- update
if [ "$MODE" = update ]; then
  grep -q "\"$BUILD\"" "$HERE/gpus.json" || check_hooks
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
  OLD=$OC/Kexts/RembrandtGfx.kext
  [ -f "$OLD/Contents/MacOS/RembrandtGfx" ] || stop "EFI/OC/Kexts has no RembrandtGfx.kext. Use --apply for a first installation."
  echo "   installed: $(kext_label "$OLD"), sha256 $(shasum -a 256 "$OLD/Contents/MacOS/RembrandtGfx" | cut -c1-16)…"
  echo "   new:       $(kext_label "$KEXT"), sha256 $(shasum -a 256 "$KEXT/Contents/MacOS/RembrandtGfx" | cut -c1-16)…"
  if cmp -s "$KEXT/Contents/MacOS/RembrandtGfx" "$OLD/Contents/MacOS/RembrandtGfx"; then
    ok "the same kext is already installed, nothing to do"; exit 0
  fi
  STAMP=$(date +%Y%m%d-%H%M%S)
  B=$BACKUPS/$STAMP
  while [ -e "$B" ]; do sleep 1; STAMP=$(date +%Y%m%d-%H%M%S); B=$BACKUPS/$STAMP; done
  echo "   1. back up the whole EFI to $B"
  echo "   2. replace EFI/OC/Kexts/RembrandtGfx.kext (config.plist is not changed)"
  printf '   Type YES to continue: '; read -r R; [ "$R" = YES ] || stop "cancelled. Nothing was written."
  mkdir -p "$B"; own "$BACKUPS"
  ditto "$MP/EFI" "$B/EFI"
  printf '%s\n' "${PUUID:-$DEV}" > "$B/efi-disk"
  own "$B"
  cmp -s "$B/EFI/OC/config.plist" "$OC/config.plist" && cmp -s "$B/EFI/OC/Kexts/RembrandtGfx.kext/Contents/MacOS/RembrandtGfx" "$OLD/Contents/MacOS/RembrandtGfx" \
    || stop "the backup does not match. Nothing was written."
  ok "backup in $B"
  # --undo goes back to before the driver; this puts back only the kext that was there until now
  BACK="bash $0 --update --kext $B/EFI/OC/Kexts/RembrandtGfx.kext"
  sudo rm -rf "$OLD"
  sudo ditto "$KEXT" "$OLD"
  cmp -s "$KEXT/Contents/MacOS/RembrandtGfx" "$OLD/Contents/MacOS/RembrandtGfx" || stop "the copied kext does not match. Run: $BACK"
  ok "RembrandtGfx.kext replaced ($(kext_label "$OLD"))"
  gva_pref
  cat <<END

Done. Restart the computer.
- To go back to the kext from before (if macOS does not start: from the installation USB stick):
    $BACK
END
  exit 0
fi

RC=0
python3 -I "$PY" detect --table "$HERE/gpus.json" --build "$BUILD" --info-out "$W/gpu-info" \
  --save-vfct "$W/VFCT.bin" --path-out "$W/gpu-path" > "$W/detect.out" || RC=$?
sed 's/^/   /' "$W/detect.out"
info() { sed -n "s/^$1=//p" "$W/gpu-info" 2>/dev/null; }
[ $RC -ne 3 ] || refuse "this computer has no graphics card with a driver in this installer (list above; the table is installer/gpus.json)."
[ -n "$(info STATE)" ] || stop "could not read the graphics cards from the macOS registry."
if [ "$(info STATE)" = unverified-revision ]; then
  warn "this $(info ID) reports PCI revision $(info REV), which has no measured boot on record."
  if [ "$MODE" = apply ] && [ $UNVERIFIED = no ]; then
    refuse "revision $(info REV) of the $(info ID) is not on record. To try it anyway, knowing the way back is --undo or the USB stick, add --unverified-revision. Tell us how it went in an issue."
  fi
fi

[ "$(info MACOS)" = verified ] || check_hooks

if [ -z "$GPU" ]; then
  [ -s "$W/gpu-path" ] || stop "could not build the GPU path. Pass --gpu-path (the guide explains how to find it)."
  GPU=$(cat "$W/gpu-path")
fi
ok "GPU path: $GPU"
# The VFCT table carries the video BIOS. When macOS does not publish it, a copy taken before is looked for:
# the one a previous installation kept, a file put next to this script or in Downloads, the tables OpenCore
# dumps to the EFI partition (SysReport), or a file on any mounted disk. Each candidate has to hold the
# video BIOS of the 1002:1506; the one used is shown, with the maker written in the table.
VFCTSRC=
find_vfct() {
  local f
  for f in "$BACKUPS"/VFCT.bin "$HERE"/VFCT*.bin "$HERE"/VFCT*.aml "$HERE"/../VFCT*.bin "$HERE"/../VFCT*.aml \
           "$RHOME"/Downloads/VFCT*.bin "$RHOME"/Downloads/VFCT*.aml "$RHOME"/Desktop/VFCT*.bin "$RHOME"/Desktop/VFCT*.aml \
           "$MP"/SysReport/ACPI/VFCT*.aml "$MP"/EFI/OC/VFCT*.bin "$MP"/EFI/OC/VFCT*.aml "$MP"/VFCT*.bin "$MP"/VFCT*.aml \
           /Volumes/*/VFCT*.bin /Volumes/*/VFCT*.aml; do
    [ -f "$f" ] || continue
    if python3 -I "$PY" vfct-info "$f" > "$W/vfct-info" 2>/dev/null; then cp "$f" "$W/VFCT.bin"; VFCTSRC=$f; return 0; fi
    echo "   $f: not a VFCT table with the video BIOS of the 1002:1506, left aside"
  done
  return 1
}
if [ -n "$VFCT" ]; then
  [ -f "$VFCT" ] || stop "--vfct: $VFCT does not exist."
  cp "$VFCT" "$W/VFCT.bin"
elif [ ! -s "$W/VFCT.bin" ]; then
  mount_efi
  step "Video BIOS (VFCT table)"
  if find_vfct; then
    ok "copy of the VFCT table found: $VFCTSRC"
    sed 's/^/   /' "$W/vfct-info"
    echo "   It must come from this same computer: a table from another model carries another video BIOS."
  else
    stop "macOS did not publish the VFCT table (the video BIOS of this computer) and no copy of it was found.
Get it once, on this same computer, from any Linux (a live USB stick is enough):
    sudo cat /sys/firmware/acpi/tables/VFCT > VFCT.bin
Put VFCT.bin in the Downloads folder of this Mac, or on the EFI partition, or leave the USB stick that has it
plugged in, and run this same command again: the installer finds the file by itself."
  fi
fi

# ---------------------------------------------------------------- ROM
step "Video BIOS for the driver"
python3 -I "$PY" rom "$W/VFCT.bin" "$W/610m-73ff-aug.rom" --vram-mb "$VRAM" | sed 's/^/   /'

# ---------------------------------------------------------------- kext
resolve_kext

# ---------------------------------------------------------------- CPU power module (optional)
if [ $POWER = yes ]; then
  step "CPU power module (MendocinoPowerManagement.kext)"
  # the kext implements C1/C2 for one processor only (family 17h, model A0h) and the pmDispatch ABI of Darwin 24.6.0
  FAM=$(sysctl -n machdep.cpu.family 2>/dev/null || echo ?); MOD=$(sysctl -n machdep.cpu.model 2>/dev/null || echo ?)
  [ "$FAM" = 23 ] && [ "$MOD" = 160 ] || stop "--power: this processor is family $FAM model $MOD; the module is only for family 23 (17h) model 160 (A0h), the Ryzen 5 7520U / Mendocino."
  [ "$(uname -r)" = 24.6.0 ] || stop "--power: kernel $(uname -r); this option pins the module to Darwin 24.6.0 (macOS 15.6 to 15.8). On Tahoe use: bash $HERE/power-mendocino.sh enable"
  if [ -d "$HERE/../MendocinoPowerManagement.kext" ]; then PMKEXT=$HERE/../MendocinoPowerManagement.kext; else
    [ -s "$W/SHA256SUMS" ] || curl -fsSL -o "$W/SHA256SUMS" "https://github.com/$REPO/releases/latest/download/SHA256SUMS" || stop "could not download the release SHA256SUMS."
    PZIP=$(awk '$2 ~ /^MendocinoPowerManagement-.*\.zip$/ {print $2; exit}' "$W/SHA256SUMS")
    [ -n "$PZIP" ] || stop "the latest release does not carry MendocinoPowerManagement; use the package that has it next to RembrandtGfx.kext."
    curl -fsSL -o "$W/$PZIP" "https://github.com/$REPO/releases/latest/download/$PZIP" || stop "could not download $PZIP."
    (cd "$W" && grep " $PZIP\$" SHA256SUMS | shasum -a 256 -c - >/dev/null) || stop "the downloaded $PZIP does not match SHA256SUMS."
    mkdir -p "$W/pm"; ditto -x -k "$W/$PZIP" "$W/pm"; PMKEXT=$W/pm/MendocinoPowerManagement.kext
  fi
  [ -f "$PMKEXT/Contents/MacOS/MendocinoPowerManagement" ] || stop "$PMKEXT is not a MendocinoPowerManagement.kext."
  ok "kext: $PMKEXT ($(shasum -a 256 "$PMKEXT/Contents/MacOS/MendocinoPowerManagement" | cut -c1-16)…)"
fi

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
if [ $POWER = yes ]; then
  # entry right after Lilu, pinned to Darwin 24.6.0, as in the HP 14-em0021la EFI the module comes from
  python3 -I - "$W/config.plist" <<'PY'
import plistlib, sys
p = sys.argv[1]; c = plistlib.load(open(p, 'rb'))
ka = c['Kernel']['Add']
ka[:] = [e for e in ka if e.get('BundlePath') != 'MendocinoPowerManagement.kext']
at = next((i + 1 for i, e in enumerate(ka) if e.get('BundlePath') == 'Lilu.kext'), 0)
ka.insert(at, {'Arch': 'x86_64', 'BundlePath': 'MendocinoPowerManagement.kext', 'Comment': 'MendocinoPowerManagement (CPU idle C1/C2)',
               'Enabled': True, 'ExecutablePath': 'Contents/MacOS/MendocinoPowerManagement', 'MaxKernel': '24.6.0',
               'MinKernel': '24.6.0', 'PlistPath': 'Contents/Info.plist'})
plistlib.dump(c, open(p, 'wb'))
print('   + Kernel/Add: MendocinoPowerManagement.kext after Lilu (MinKernel = MaxKernel = 24.6.0)')
PY
fi
step "Changes to config.plist"
python3 -I "$PY" config "$W/config.plist" --rom "$W/610m-73ff-aug.rom" --gpu-path "$GPU" --dry-run | sed 's/^/  /'

if [ "$MODE" = check ]; then
  printf '\nCheck finished. Nothing was written to the EFI.\nTo install, run the same command adding --apply.\n'
  exit 0
fi

# ---------------------------------------------------------------- apply
step "Installation"
STAMP=$(date +%Y%m%d-%H%M%S)
B=$BACKUPS/$STAMP
while [ -e "$B" ]; do sleep 1; STAMP=$(date +%Y%m%d-%H%M%S); B=$BACKUPS/$STAMP; done   # a backup is never written over another
echo "   1. back up the whole EFI to $B, and EFI/OC again inside the EFI partition (EFI/$ESPCOPY)"
echo "   2. copy RembrandtGfx.kext$( [ $LILU = no ] && printf ', Lilu.kext')$( [ $POWER = yes ] && printf ', MendocinoPowerManagement.kext') to EFI/OC/Kexts"
echo "   3. write config.plist with the changes above"
[ $AUTOCHECK = no ] || echo "   4. leave the check to run by itself at the first login after the restart"
printf '   Type YES to continue: '; read -r R; [ "$R" = YES ] || stop "cancelled. Nothing was written."
mkdir -p "$B"; own "$BACKUPS"
ditto "$MP/EFI" "$B/EFI"
printf '%s\n' "${PUUID:-$DEV}" > "$B/efi-disk"
[ -f "$B/EFI/OC/config.plist" ] && cmp -s "$B/EFI/OC/config.plist" "$OC/config.plist" || stop "the backup does not match. Nothing was written."
ok "backup in $B"
# second copy, inside the EFI partition itself: from another system (Linux, the USB stick, the UEFI shell)
# the way back is to rename EFI/OC away and EFI/OC-backup-610m to EFI/OC
NEED=$(du -sk "$OC" | cut -f1)
NEWK=$(du -sk "$KEXT" | cut -f1); [ $POWER = no ] || NEWK=$((NEWK + $(du -sk "$PMKEXT" | cut -f1)))
OLDK=0; [ ! -d "$MP/EFI/$ESPCOPY" ] || OLDK=$(du -sk "$MP/EFI/$ESPCOPY" | cut -f1)
FREE=$(df -k "$MP" | awk 'NR==2 {print $4}')
if grep -q 'RembrandtGfx\.kext' "$OC/config.plist" && [ -f "$MP/EFI/$ESPCOPY/config.plist" ] \
   && ! grep -q 'RembrandtGfx\.kext' "$MP/EFI/$ESPCOPY/config.plist"; then
  ok "EFI/$ESPCOPY kept: it is the copy from before the driver was first installed"
elif [ $((FREE + OLDK)) -gt $((NEED + NEWK + 8192)) ]; then
  sudo rm -rf "$MP/EFI/$ESPCOPY"
  sudo ditto "$OC" "$MP/EFI/$ESPCOPY"
  cmp -s "$MP/EFI/$ESPCOPY/config.plist" "$OC/config.plist" || stop "the copy inside the EFI partition does not match. Nothing else was written."
  printf 'Copy of EFI/OC made on %s, before the Radeon 610M driver was installed.\nTo go back from another system: rename EFI/OC to EFI/OC-with-610m and EFI/%s to EFI/OC.\n' "$STAMP" "$ESPCOPY" > "$W/README.txt"
  sudo cp "$W/README.txt" "$MP/EFI/$ESPCOPY/README-610M.txt"
  ok "second copy inside the EFI partition: EFI/$ESPCOPY"
else
  warn "the EFI partition has no room for a second copy of EFI/OC ($((FREE / 1024)) MB free, $(((NEED + NEWK + 8192) / 1024)) MB needed). The backup in $B is the only one."
fi
if [ $LILU = no ]; then
  curl -fsSL -o "$W/lilu.zip" "$LILU_URL" || stop "could not download Lilu."
  mkdir -p "$W/lilu" && ditto -x -k "$W/lilu.zip" "$W/lilu"
  sudo ditto "$W/lilu/Lilu.kext" "$OC/Kexts/Lilu.kext"
  ok "Lilu 1.7.2 installed"
fi
sudo rm -rf "$OC/Kexts/RembrandtGfx.kext"
sudo ditto "$KEXT" "$OC/Kexts/RembrandtGfx.kext"
ok "RembrandtGfx.kext installed"
if [ $POWER = yes ]; then
  sudo rm -rf "$OC/Kexts/MendocinoPowerManagement.kext"
  sudo ditto "$PMKEXT" "$OC/Kexts/MendocinoPowerManagement.kext"
  ok "MendocinoPowerManagement.kext installed"
fi
python3 -I "$PY" config "$W/config.plist" --rom "$W/610m-73ff-aug.rom" --gpu-path "$GPU" | tail -1 | sed 's/^/   /'
sudo cp "$W/config.plist" "$OC/config.plist"
cmp -s "$W/config.plist" "$OC/config.plist" || stop "the written config.plist does not match. Run: bash $0 --undo"
ok "config.plist written"
gva_pref
printf 'stamp=%s\nboot=%s\ngpu=%s rev %s\nmacos=%s (%s)\nkext=%s\nbackup=%s\n' "$STAMP" "$(boot_time)" "$(info ID)" "$(info REV)" \
  "$VER" "$BUILD" "$(shasum -a 256 "$KEXT/Contents/MacOS/RembrandtGfx" | cut -c1-16)" "$B" > "$RECORD"
# the video BIOS table stays with the backups: the next installation on this computer finds it there
# (from here on the EFI is written: a step that fails warns and the installation goes on to its end)
cp "$W/VFCT.bin" "$BACKUPS/VFCT.bin" 2>/dev/null || true
# a copy of the installer stays there too: the folder it was run from (Downloads, a USB stick) may be gone
# when the way back is needed, and a LaunchAgent cannot read Downloads
TOOL=$BACKUPS/tool
KEPT=yes
mkdir -p "$TOOL" 2>/dev/null && cp "$HERE"/install-610m.sh "$HERE"/check-610m.sh "$HERE"/after-restart.sh "$HERE"/radeon610m.py "$HERE"/gpus.json "$HERE"/check-binaries.py "$TOOL/" 2>/dev/null || KEPT=no
[ $KEPT = yes ] || { warn "could not keep a copy of the installer in $TOOL; the way back is: bash $HERE/install-610m.sh --undo"; TOOL=$HERE; }
SCHEDULED=no
if [ $AUTOCHECK = yes ] && [ $KEPT = yes ]; then
  # runs once, at the first login after the restart: after-restart.sh writes the report and opens it on the screen
  AD=$(dirname "$AGENTFILE")
  [ -d "$AD" ] || { mkdir -p "$AD" 2>/dev/null && own "$AD" || true; }
  cat > "$AGENTFILE" 2>/dev/null <<END && SCHEDULED=yes
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$AGENT</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$TOOL/after-restart.sh</string><string>$AGENTFILE</string></array>
  <key>RunAtLoad</key><true/>
  <key>StandardOutPath</key><string>$BACKUPS/after-restart.out</string>
  <key>StandardErrorPath</key><string>$BACKUPS/after-restart.out</string>
</dict>
</plist>
END
  own "$AGENTFILE"
  [ $SCHEDULED = yes ] && ok "the check will run by itself at the first login after the restart" \
    || warn "the check could not be left to run by itself; after the restart run: bash $TOOL/install-610m.sh --check"
fi
own "$BACKUPS"
cat <<END

Done. The driver is in the EFI; it starts working after the computer restarts.
$( [ $SCHEDULED = yes ] && echo "- After the restart, log in and wait about a minute: a report opens on the screen saying whether the driver came up.
  It is also saved in $BACKUPS" || echo "- After the restart, check whether the driver came up:
    bash $TOOL/install-610m.sh --check" )
- To go back to how it was:
    bash $TOOL/install-610m.sh --undo
- If macOS does not start: start from the installation USB stick (or another EFI) and run that same --undo,
  or, from any other system, in the EFI partition rename EFI/OC to EFI/OC-with-610m and EFI/$ESPCOPY to EFI/OC.
  The backup is in $B

END
printf 'Restart now? Save what is open in other programs first. Type YES to restart, or just Enter to do it later: '
read -r R || R=
if [ "$R" = YES ]; then
  cleanup
  echo "Restarting."
  osascript -e 'tell application "System Events" to restart' >/dev/null 2>&1 || sudo shutdown -r now
else
  echo "Not restarted. Restart the Mac when you can."
fi
