#!/bin/bash
# Turns the hardware-video test on and off in OpenCore's config.plist, and puts things back if a test
# boot goes wrong. See docs/vcn/RESEARCH.md. Steps (boot-args):
#   1  -rmbvcnfw              VCN firmware + PMFW power-up (patch 0055)
#   2  -rmbvcnfw -rmbmmhub23  plus the accelerator's MM hub table on MMHUB 2.3 offsets (patch 0056)
#   3  -rmbvcnfw -rmbmmhub23 -rmbvcndecode
#                             plus video given back to VideoToolbox once VCN is ready (patch 0060).
#                             The first step that sends decode work to VCN: may hang the GPU.
#   4  step 3 + -rmbmmctx0    plus MM hub context 0 copied from the GC hub's at VCN queue start (0061)
#   5  step 3 + -rmbvcnagp    plus the MM hub's AGP aperture over the VRAM carve-out (0063)
#   6  step 5 + -rmbmmhubcfg  plus the MM hub's TLB/L2/fault setup copied from the GC hub (0069)
#   Steps 3 to 5 need kext 0064: its hang guard completes VCN's jobs after a VCN hang, so a hang
#   costs one GPU restart. Without it Apple replayed the hung job until the machine froze.
#   Decode on this SMBIOS (MacBookPro16,2) also needs: defaults write com.apple.AppleGVA gvaForceAMDKE -bool YES
#
#   Since kext 0072 hardware video is ON BY DEFAULT: with none of the step boot-args (and no -rmbnovcn)
#   the kext runs step 6. A step boot-arg given explicitly makes the boot-args choose, as before.
#
#   bash vcn-test.sh status           show the boot-args in config.plist and the installed kext (default)
#   bash vcn-test.sh default          remove every step boot-arg and -rmbnovcn: the kext's default (0072: step 6)
#   bash vcn-test.sh enable [--step N] back up config.plist and the kext, then set step N (default 2)
#   bash vcn-test.sh disable          FALLBACK: remove every test boot-arg (and -rmbvcn) and add -rmbnovcn
#   bash vcn-test.sh restore      FALLBACK: put back config.plist and RembrandtGfx.kext from the
#                                 newest backup of this script taken with the test off
#
# If the test boot hangs or panics: boot the fallback OpenCore entry or the rescue USB stick, open
# Terminal and run 'bash vcn-test.sh disable'. Without the test boot-args the kext behaves as 0054.
# To go back one step only (e.g. step 2 failed, step 1 worked): 'bash vcn-test.sh enable --step 1'.
# Without macOS at all (Recovery, another computer): see "By hand" in docs/vcn/RESEARCH.md.
#
# Options:
#   --efi DISK      EFI partition with the OpenCore to change, e.g. disk0s1. Default: the partition
#                   saved in the newest backup (vcn-test or install-610m), else the one OpenCore booted
#                   from. Pass it when you booted from the USB stick and there is no backup yet.
#   --config FILE   work on this config.plist instead (no EFI mount; the kext is FILE's ../Kexts).
#   --step N        for enable: 1 to 6 (default 2).
#   --yes           do not ask before writing.
set -euo pipefail

OCGUID=4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102
BOOTGUID=7C436110-AB2A-4BBB-A880-FE41995C9F82
KEY=":NVRAM:Add:$BOOTGUID:boot-args"
PB=/usr/libexec/PlistBuddy
BACKUPS=${RADEON610M_BACKUPS:-$HOME/Radeon610M-backup}
STEP=2
ALL_TEST_ARGS=(-rmbvcnfw -rmbmmhub23 -rmbvcndecode -rmbmmctx0 -rmbvcnagp -rmbmmhubcfg -rmbnovcn)              # every test boot-arg, by step
FALLBACK_REMOVE=(-rmbvcnfw -rmbmmhub23 -rmbvcndecode -rmbmmctx0 -rmbvcnagp -rmbmmhubcfg -rmbvcn)     # what 'disable' removes: -rmbvcn alone brings back the old VCN panic

MODE=status; EFIDISK=; CONFIG=; YES=
while [ $# -gt 0 ]; do
  case "$1" in
    status|enable|disable|restore|default) MODE=$1 ;;
    --efi) EFIDISK=$2; shift ;;
    --config) CONFIG=$2; shift ;;
    --step) STEP=$2; shift ;;
    --yes) YES=1 ;;
    -h|--help) sed -n '2,27p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1 (see --help)"; exit 2 ;;
  esac
  shift
done

case "$STEP" in
  1) TEST_ARGS=(-rmbvcnfw); MIN_KEXT=55 ;;
  2) TEST_ARGS=(-rmbvcnfw -rmbmmhub23); MIN_KEXT=56 ;;
  3) TEST_ARGS=(-rmbvcnfw -rmbmmhub23 -rmbvcndecode); MIN_KEXT=64 ;;
  4) TEST_ARGS=(-rmbvcnfw -rmbmmhub23 -rmbvcndecode -rmbmmctx0); MIN_KEXT=64 ;;
  5) TEST_ARGS=(-rmbvcnfw -rmbmmhub23 -rmbvcndecode -rmbvcnagp); MIN_KEXT=64 ;;
  6) TEST_ARGS=(-rmbvcnfw -rmbmmhub23 -rmbvcndecode -rmbvcnagp -rmbmmhubcfg); MIN_KEXT=69 ;;
  *) echo "--step must be 1 to 6"; exit 2 ;;
esac

step() { printf '\n== %s\n' "$*"; }
ok() { printf '   ok  %s\n' "$*"; }
warn() { printf '   WARNING  %s\n' "$*"; }
stop() { printf '\nSTOPPED: %s\n' "$*" >&2; exit 1; }
confirm() {
  [ -n "$YES" ] && return 0
  printf '   %s Type YES to continue: ' "$1"; read -r R; [ "$R" = YES ] || stop "cancelled, nothing written."
}

[ "$(uname -s)" = Darwin ] || stop "this script runs on macOS."
[ -x "$PB" ] || stop "$PB is missing."

MP=; MOUNTED=; SUDO=sudo
cleanup() { [ -n "$MOUNTED" ] && diskutil unmount "$MP" >/dev/null 2>&1 || true; }
trap cleanup EXIT

newest_backup() {  # newest backup folder that records an EFI partition (vcn-test or install-610m)
  ls -1d "$BACKUPS"/*/ 2>/dev/null | sort | while read -r d; do
    { [ -f "$d/efi-disk" ] || [ -f "$d/efi-disco" ]; } && echo "${d%/}"
  done | tail -1
}

# ---------------------------------------------------------------- where the config is
if [ -n "$CONFIG" ]; then
  [ -f "$CONFIG" ] || stop "$CONFIG does not exist."
  CONFIG=$(cd "$(dirname "$CONFIG")" && pwd)/$(basename "$CONFIG")
  OC=$(dirname "$CONFIG"); PUUID=file; SUDO=
  [ -w "$CONFIG" ] || SUDO=sudo
else
  step "OpenCore EFI partition"
  SRC=
  if [ -z "$EFIDISK" ]; then
    B=$(newest_backup || true)
    for f in efi-disk efi-disco; do
      if [ -z "$EFIDISK" ] && [ -n "$B" ] && [ -f "$B/$f" ]; then EFIDISK=$(cat "$B/$f"); SRC="saved in $B"; fi
    done
  fi
  if [ -z "$EFIDISK" ]; then
    BP=$(nvram "$OCGUID:boot-path" 2>/dev/null | cut -f2- || true)
    EFIDISK=$(printf '%s' "$BP" | grep -Eio 'GPT,[0-9A-F-]{36}' | head -1 | cut -c5- || true)
    SRC="the partition OpenCore booted from"
    [ -n "$EFIDISK" ] || stop "could not find the OpenCore EFI. Pass --efi diskXsY (see: diskutil list)."
  fi
  INFO=$(diskutil info "$EFIDISK") || stop "diskutil does not recognize '$EFIDISK'."
  DEV=$(printf '%s\n' "$INFO" | sed -n 's/^ *Device Identifier: *//p')
  PUUID=$(printf '%s\n' "$INFO" | sed -n 's/^ *Disk \/ Partition UUID: *//p')
  printf '%s\n' "$INFO" | grep -Eq 'Partition Type: +EFI' || stop "$DEV is not an EFI partition."
  ok "$DEV ($SRC)"
  if printf '%s\n' "$INFO" | grep -Eq '(Removable Media|Device Location): +(Removable|External)'; then
    warn "$DEV is on an external/removable disk (USB stick?). If you booted from the rescue stick, pass"
    warn "the INTERNAL disk's EFI with --efi (diskutil list shows it as EFI on the internal disk)."
    [ "$MODE" = status ] || confirm "Change the OpenCore on this external disk anyway?"
  fi
  MP=$(printf '%s\n' "$INFO" | sed -n 's/^ *Mount Point: *//p')
  if [ -z "$MP" ]; then
    echo "   mounting $DEV (asks for the administrator password)"
    sudo diskutil mount "$DEV" >/dev/null || stop "could not mount $DEV."
    MOUNTED=1
    MP=$(diskutil info "$DEV" | sed -n 's/^ *Mount Point: *//p')
  fi
  OC=$MP/EFI/OC; CONFIG=$OC/config.plist
  [ -f "$CONFIG" ] || stop "there is no EFI/OC/config.plist on $DEV ($MP)."
  ok "OpenCore at $OC"
fi
KEXT=$OC/Kexts/RembrandtGfx.kext

# ---------------------------------------------------------------- helpers
get_args() { "$PB" -c "Print $KEY" "$CONFIG" 2>/dev/null || true; }
set_args() {
  if "$PB" -c "Print $KEY" "$CONFIG" >/dev/null 2>&1; then
    $SUDO "$PB" -c "Set $KEY $1" "$CONFIG"
  else
    $SUDO "$PB" -c "Add $KEY string $1" "$CONFIG"
  fi
  # OpenCore only applies a config boot-args that NVRAM > Delete lists (the installer adds it).
  "$PB" -c "Print :NVRAM:Delete:$BOOTGUID" "$CONFIG" 2>/dev/null | grep -qx ' *boot-args' ||
    warn "NVRAM > Delete > $BOOTGUID has no 'boot-args': OpenCore may keep the old boot-args in NVRAM."
  plutil -lint "$CONFIG" >/dev/null || stop "config.plist no longer parses! Run: bash $0 restore"
}
has() { local a; for a in $1; do [ "$a" = "$2" ] && return 0; done; return 1; }
without() {  # $1 = args, rest = args to drop
  local out=() a d keep; for a in $1; do keep=1; for d in "${@:2}"; do [ "$a" = "$d" ] && keep=; done; [ -n "$keep" ] && out+=("$a"); done
  echo "${out[*]-}"
}
kext_label() {
  local bin=$KEXT/Contents/MacOS/RembrandtGfx
  [ -f "$bin" ] || { echo "not installed"; return; }
  local l; l=$(strings "$bin" | grep -Eo 'kext patch 0[0-9]+' | head -1 || true)
  echo "${l:-unknown label}, sha256 $(shasum -a 256 "$bin" | cut -c1-16)…"
}
kext_num() {  # 0248 -> 248; "kext patch 0071 (Radeon 610M port" -> 1071: the numbers started again on v0060
  local l n; l=$(strings "$KEXT/Contents/MacOS/RembrandtGfx" 2>/dev/null | grep -Eo 'kext patch 0[0-9]+( \(Radeon 610M port)?' | head -1 || true)
  [ -n "$l" ] || return 0
  n=$(printf '%s' "$l" | cut -c12-15); n=$((10#$n))
  case "$l" in *Radeon*) [ $n -lt 71 ] || n=$((n + 1000)) ;; esac
  echo $n
}
backup() {  # config.plist + kext + which partition, so 'restore' can put them back
  local d; d=$BACKUPS/vcn-test-$(date +%Y%m%d-%H%M%S)
  mkdir -p "$d"
  cp "$CONFIG" "$d/config.plist"
  [ -d "$KEXT" ] && ditto "$KEXT" "$d/RembrandtGfx.kext"
  [ "$PUUID" = file ] || echo "$PUUID" > "$d/efi-disk"
  ok "backup: $d"
}

ARGS=$(get_args)
step "Now"
echo "   boot-args in config.plist: ${ARGS:-<none>}"
echo "   RembrandtGfx.kext:         $(kext_label)"
if has "$ARGS" -rmbmmhubcfg && has "$ARGS" -rmbvcnagp && has "$ARGS" -rmbvcndecode && has "$ARGS" -rmbmmhub23 && has "$ARGS" -rmbvcnfw; then echo "   hardware-video test:       ON, step 6 (-rmbvcnfw -rmbmmhub23 -rmbvcndecode -rmbvcnagp -rmbmmhubcfg)"
elif has "$ARGS" -rmbvcnagp && has "$ARGS" -rmbvcndecode && has "$ARGS" -rmbmmhub23 && has "$ARGS" -rmbvcnfw; then echo "   hardware-video test:       ON, step 5 (-rmbvcnfw -rmbmmhub23 -rmbvcndecode -rmbvcnagp)"
elif has "$ARGS" -rmbmmctx0 && has "$ARGS" -rmbvcndecode && has "$ARGS" -rmbmmhub23 && has "$ARGS" -rmbvcnfw; then echo "   hardware-video test:       ON, step 4 (-rmbvcnfw -rmbmmhub23 -rmbvcndecode -rmbmmctx0)"
elif has "$ARGS" -rmbvcndecode && has "$ARGS" -rmbmmhub23 && has "$ARGS" -rmbvcnfw; then echo "   hardware-video test:       ON, step 3 (-rmbvcnfw -rmbmmhub23 -rmbvcndecode)"
elif has "$ARGS" -rmbmmhub23 && has "$ARGS" -rmbvcnfw; then echo "   hardware-video test:       ON, step 2 (-rmbvcnfw -rmbmmhub23)"
elif has "$ARGS" -rmbvcnfw; then echo "   hardware-video test:       ON, step 1 (-rmbvcnfw)"
elif has "$ARGS" -rmbmmhub23; then echo "   hardware-video test:       ON, -rmbmmhub23 only"
elif has "$ARGS" -rmbnovcn; then echo "   hardware video:            OFF (-rmbnovcn)"
else
  N=$(kext_num)
  if [ -n "$N" ] && [ "$N" -ge 72 ]; then echo "   hardware video:            ON by default (step 6; no VCN boot-arg)"
  else echo "   hardware-video test:       off"; fi
fi
has "$ARGS" -rmbvcn && warn "-rmbvcn is set: video is shown to VideoToolbox. Until the MMHUB fix it can panic."
if [ "$MODE" = status ]; then
  RUN=$(nvram boot-args 2>/dev/null | cut -f2- || true)
  echo "   boot-args of this boot:    ${RUN:-<none>}"
  exit 0
fi

# ---------------------------------------------------------------- enable / disable / restore
case "$MODE" in
  enable)
    L=$(kext_label); N=$(kext_num)
    [ -n "$N" ] && [ "$N" -ge "$MIN_KEXT" ] || stop "step $STEP needs kext 00$MIN_KEXT or newer, installed: $L. Install it first:
   bash install-610m.sh --update --kext ~/fzdrv/out/RembrandtGfx.kext"
    NEW=$(without "$ARGS" "${ALL_TEST_ARGS[@]}"); for a in "${TEST_ARGS[@]}"; do NEW="$NEW $a"; done; NEW=${NEW# }
    [ "$NEW" = "$ARGS" ] && { ok "step $STEP already on, nothing to do"; exit 0; }
    step "Turn the test on (step $STEP)"
    echo "   new boot-args: $NEW"
    confirm "Writes config.plist (after a backup)."
    backup; set_args "$NEW"
    ok "step $STEP on. Restart. If the boot fails: fallback entry or rescue stick, then: bash $0 disable"
    ;;
  default)
    NEW=$(without "$ARGS" "${FALLBACK_REMOVE[@]}" -rmbnovcn)
    [ "$NEW" = "$ARGS" ] && { ok "already the kext's default, nothing to do"; exit 0; }
    step "Back to the kext's default (0072 and newer: hardware video on, step 6)"
    echo "   new boot-args: ${NEW:-<none>}"
    confirm "Writes config.plist (after a backup)."
    backup; set_args "$NEW"
    ok "default. Restart."
    ;;
  disable)
    NEW=$(without "$ARGS" "${FALLBACK_REMOVE[@]}" -rmbnovcn); NEW="${NEW:+$NEW }-rmbnovcn"
    [ "$NEW" = "$ARGS" ] && { ok "already off, nothing to do"; exit 0; }
    step "Turn the test off"
    echo "   new boot-args: ${NEW:-<none>}"
    confirm "Writes config.plist (after a backup)."
    backup; set_args "$NEW"
    ok "off (-rmbnovcn). Restart: the driver runs without hardware video."
    ;;
  restore)
    # Every enable/disable backs up the config as it was before it wrote. The state from before the
    # test is the newest of those backups for this partition whose boot-args have no test boot-arg.
    B=
    for d in $(ls -1d "$BACKUPS"/vcn-test-*/ 2>/dev/null | sort -r); do
      d=${d%/}
      [ "$(cat "$d/efi-disk" 2>/dev/null || echo file)" = "$PUUID" ] && [ -f "$d/config.plist" ] || continue
      BA=$("$PB" -c "Print $KEY" "$d/config.plist" 2>/dev/null || true)
      { has "$BA" -rmbvcnfw || has "$BA" -rmbmmhub23; } && continue
      B=$d; break
    done
    [ -n "$B" ] || stop "no vcn-test backup with the test off for this partition in $BACKUPS.
   'bash $0 disable' turns the test off; 'bash install-610m.sh --undo' restores the whole EFI/OC."
    step "Restore from $B"
    echo "   boot-args there: $("$PB" -c "Print $KEY" "$B/config.plist" 2>/dev/null || echo '<none>')"
    if [ -d "$B/RembrandtGfx.kext" ]; then echo "   kext there:      $(KEXT=$B/RembrandtGfx.kext kext_label)"; fi
    echo "   (all backups: ls $BACKUPS)"
    confirm "Replaces config.plist and RembrandtGfx.kext in $OC."
    plutil -lint "$B/config.plist" >/dev/null || stop "the backup's config.plist does not parse."
    $SUDO cp "$B/config.plist" "$CONFIG"
    if [ -d "$B/RembrandtGfx.kext" ]; then $SUDO rm -rf "$KEXT"; $SUDO ditto "$B/RembrandtGfx.kext" "$KEXT"; fi
    ok "restored. Restart."
    ;;
esac
