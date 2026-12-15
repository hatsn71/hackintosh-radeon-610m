#!/bin/bash
# Switches the CPU power module between AMDRyzenCPUPowerManagement (+ SMCAMDProcessor) and
# MendocinoPowerManagement (CPU idle C1 MWAIT / C2 SystemIO for the Ryzen 5 7520U, source in
# third_party/mendocino). Both register XNU's pmDispatch, and a second registration panics the kernel
# ("Attempt to re-register power management interface"), so only one of them may load.
#
#   bash power-mendocino.sh status                  what the config.plist loads now
#   bash power-mendocino.sh enable [--mode c1|c2|hlt] [--kext DIR]
#                                                   install MendocinoPowerManagement.kext, load it after Lilu,
#                                                   disable AMDRyzenCPUPowerManagement and SMCAMDProcessor, and
#                                                   set the idle boot-arg (-rmbpmidle-c1 by default)
#   bash power-mendocino.sh disable                 back to AMDRyzenCPUPowerManagement + SMCAMDProcessor
#   bash power-mendocino.sh restore                 put back the config.plist from the newest backup of this script
#
# Without an idle boot-arg MendocinoPowerManagement does not register at all. Its pmDispatch ABI
# (PM_DISPATCH_VERSION 102) is the same in xnu-11417 (Sequoia) and xnu-12377 (Tahoe). With it, the
# CPU temperature sensors of SMCAMDProcessor and AMD Power Gadget's boost/P-state controls are gone.
# Options: --efi DISK, --config FILE (work on a copy), --yes (do not ask).
set -euo pipefail

OCGUID=4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102
BOOTGUID=7C436110-AB2A-4BBB-A880-FE41995C9F82
HERE=$(cd "$(dirname "$0")" && pwd)
BACKUPS=${RADEON610M_BACKUPS:-$HOME/Radeon610M-backup}
IDLE_ARGS=(-rmbpmidle-c1 -rmbpmidle-c2 -rmbpmidle-hlt)

MODE=status; EFIDISK=; CONFIG=; YES=; IDLE=c1; PMKEXT=
while [ $# -gt 0 ]; do
  case "$1" in
    status|enable|disable|restore) MODE=$1 ;;
    --mode) IDLE=$2; shift ;;
    --kext) PMKEXT=$2; shift ;;
    --efi) EFIDISK=$2; shift ;;
    --config) CONFIG=$2; shift ;;
    --yes) YES=1 ;;
    -h|--help) sed -n '2,19p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1 (see --help)"; exit 2 ;;
  esac
  shift
done
case "$IDLE" in c1|c2|hlt) ;; *) echo "--mode must be c1, c2 or hlt"; exit 2 ;; esac

step() { printf '\n== %s\n' "$*"; }
ok() { printf '   ok  %s\n' "$*"; }
warn() { printf '   WARNING  %s\n' "$*"; }
stop() { printf '\nSTOPPED: %s\n' "$*" >&2; exit 1; }
confirm() {
  [ -n "$YES" ] && return 0
  printf '   %s Type YES to continue: ' "$1"; read -r R; [ "$R" = YES ] || stop "cancelled, nothing written."
}

[ "$(uname -s)" = Darwin ] || stop "this script runs on macOS."
MP=; MOUNTED=; SUDO=sudo
cleanup() { [ -n "$MOUNTED" ] && diskutil unmount "$MP" >/dev/null 2>&1 || true; }
trap cleanup EXIT

if [ "$MODE" = enable ]; then
  FAM=$(sysctl -n machdep.cpu.family 2>/dev/null || echo ?); MOD=$(sysctl -n machdep.cpu.model 2>/dev/null || echo ?)
  [ "$FAM" = 23 ] && [ "$MOD" = 160 ] || stop "this processor is family $FAM model $MOD; MendocinoPowerManagement is only for family 23 (17h) model 160 (A0h)."
  if [ -z "$PMKEXT" ]; then
    for d in "$HERE/../MendocinoPowerManagement.kext" "$HERE/../third_party/mendocino/MendocinoPowerManagement/MendocinoPowerManagement.kext"; do
      [ -z "$PMKEXT" ] && [ -d "$d" ] && PMKEXT=$d
    done
  fi
  [ -n "$PMKEXT" ] && [ -f "$PMKEXT/Contents/MacOS/MendocinoPowerManagement" ] ||
    stop "no MendocinoPowerManagement.kext. Build it (third_party/mendocino/MendocinoPowerManagement: make) and pass --kext."
fi

# ---------------------------------------------------------------- where the config is
if [ -n "$CONFIG" ]; then
  [ -f "$CONFIG" ] || stop "$CONFIG does not exist."
  CONFIG=$(cd "$(dirname "$CONFIG")" && pwd)/$(basename "$CONFIG"); OC=$(dirname "$CONFIG"); PUUID=file
  [ -w "$CONFIG" ] && SUDO=
else
  step "OpenCore EFI partition"
  if [ -z "$EFIDISK" ]; then
    BP=$(nvram "$OCGUID:boot-path" 2>/dev/null | cut -f2- || true)
    EFIDISK=$(printf '%s' "$BP" | grep -Eio 'GPT,[0-9A-F-]{36}' | head -1 | cut -c5- || true)
    [ -n "$EFIDISK" ] || stop "could not find the OpenCore EFI. Pass --efi diskXsY (see: diskutil list)."
  fi
  INFO=$(diskutil info "$EFIDISK") || stop "diskutil does not recognize '$EFIDISK'."
  DEV=$(printf '%s\n' "$INFO" | sed -n 's/^ *Device Identifier: *//p')
  PUUID=$(printf '%s\n' "$INFO" | sed -n 's/^ *Disk \/ Partition UUID: *//p')
  printf '%s\n' "$INFO" | grep -Eq 'Partition Type: +EFI' || stop "$DEV is not an EFI partition."
  MP=$(printf '%s\n' "$INFO" | sed -n 's/^ *Mount Point: *//p')
  if [ -z "$MP" ]; then
    echo "   mounting $DEV (asks for the administrator password)"
    sudo diskutil mount "$DEV" >/dev/null || stop "could not mount $DEV."
    MOUNTED=1; MP=$(diskutil info "$DEV" | sed -n 's/^ *Mount Point: *//p')
  fi
  OC=$MP/EFI/OC; CONFIG=$OC/config.plist
  [ -f "$CONFIG" ] || stop "there is no EFI/OC/config.plist on $DEV ($MP)."
  ok "OpenCore at $OC"
fi

# Reads or edits Kernel > Add and boot-args. Prints the state; with an action writes the new plist to $2.
plist_tool() {
  python3 -I - "$CONFIG" "$@" <<'PY'
import plistlib, sys
src, action = sys.argv[1], sys.argv[2]
out = sys.argv[3] if len(sys.argv) > 3 else None
idle = sys.argv[4] if len(sys.argv) > 4 else 'c1'
BOOT = '7C436110-AB2A-4BBB-A880-FE41995C9F82'
IDLE = ['-rmbpmidle-c1', '-rmbpmidle-c2', '-rmbpmidle-hlt']
AMD = ('AMDRyzenCPUPowerManagement.kext', 'SMCAMDProcessor.kext')
c = plistlib.load(open(src, 'rb'))
ka = c['Kernel']['Add']
nv = c.setdefault('NVRAM', {}).setdefault('Add', {}).setdefault(BOOT, {})
args = nv.get('boot-args', '').split()
def show():
    for e in ka:
        b = e.get('BundlePath', '')
        if b in AMD + ('MendocinoPowerManagement.kext', 'Lilu.kext'):
            print('   %-36s %s%s' % (b, 'enabled' if e.get('Enabled') else 'disabled',
                  (' (kernel %s..%s)' % (e.get('MinKernel') or '-', e.get('MaxKernel') or '-')) if b.startswith('Mendocino') else ''))
    print('   idle boot-arg: %s' % (' '.join(a for a in args if a in IDLE) or 'none'))
if action == 'status':
    show(); sys.exit(0)
if action == 'enable':
    ka[:] = [e for e in ka if e.get('BundlePath') != 'MendocinoPowerManagement.kext']
    at = next((i + 1 for i, e in enumerate(ka) if e.get('BundlePath') == 'Lilu.kext'), None)
    if at is None: sys.exit('   no Lilu.kext in Kernel > Add')
    ka.insert(at, {'Arch': 'x86_64', 'BundlePath': 'MendocinoPowerManagement.kext',
                   'Comment': 'MendocinoPowerManagement 0.4.2 (CPU idle C1/C2), instead of AMDRyzenCPUPowerManagement',
                   'Enabled': True, 'ExecutablePath': 'Contents/MacOS/MendocinoPowerManagement', 'MaxKernel': '',
                   'MinKernel': '24.6.0', 'PlistPath': 'Contents/Info.plist'})
    for e in ka:
        if e.get('BundlePath') in AMD: e['Enabled'] = False
    args = [a for a in args if a not in IDLE] + ['-rmbpmidle-' + idle]
elif action == 'disable':
    for e in ka:
        if e.get('BundlePath') == 'MendocinoPowerManagement.kext': e['Enabled'] = False
        if e.get('BundlePath') in AMD: e['Enabled'] = True
    args = [a for a in args if a not in IDLE]
nv['boot-args'] = ' '.join(args)
plistlib.dump(c, open(out, 'wb'))
c = plistlib.load(open(out, 'rb')); ka = c['Kernel']['Add']; args = c['NVRAM']['Add'][BOOT]['boot-args'].split()
print('   new:'); show()
PY
}

backup() {
  local d; d=$BACKUPS/power-$(date +%Y%m%d-%H%M%S)
  mkdir -p "$d"
  cp "$CONFIG" "$d/config.plist"
  printf '%s\n' "$PUUID" > "$d/efi-disk"
  [ -d "$OC/Kexts/MendocinoPowerManagement.kext" ] && ditto "$OC/Kexts/MendocinoPowerManagement.kext" "$d/MendocinoPowerManagement.kext"
  cmp -s "$CONFIG" "$d/config.plist" || stop "the backup does not match. Nothing was written."
  ok "backup: $d"
}

step "Now"
plist_tool status

case "$MODE" in
  status) exit 0 ;;
  restore)
    B=$(ls -1d "$BACKUPS"/power-*/ 2>/dev/null | sort | tail -1 || true)
    [ -n "$B" ] && [ -f "$B/config.plist" ] || stop "no backup of this script in $BACKUPS."
    confirm "Put back the config.plist from $B?"
    $SUDO cp "$B/config.plist" "$CONFIG"; ok "config.plist restored. Restart."; exit 0 ;;
esac

T=$(mktemp -d /tmp/power-mendocino.XXXXXX)
plist_tool "$MODE" "$T/config.plist" "$IDLE"
plutil -lint "$T/config.plist" >/dev/null || stop "the new config.plist does not parse. Nothing was written."
if [ "$MODE" = enable ]; then
  echo "   kext: $PMKEXT ($(shasum -a 256 "$PMKEXT/Contents/MacOS/MendocinoPowerManagement" | cut -c1-16)…)"
  warn "SMCAMDProcessor's CPU temperature sensors, AMD Power Gadget and its boost control stop working."
fi
confirm "Write config.plist${PMKEXT:+ and copy MendocinoPowerManagement.kext}?"
backup
if [ "$MODE" = enable ]; then
  $SUDO rm -rf "$OC/Kexts/MendocinoPowerManagement.kext"
  $SUDO ditto "$PMKEXT" "$OC/Kexts/MendocinoPowerManagement.kext"
  ok "MendocinoPowerManagement.kext copied"
fi
$SUDO cp "$T/config.plist" "$CONFIG"
cmp -s "$T/config.plist" "$CONFIG" || stop "the written config.plist does not match. Run: bash $0 restore"
rm -rf "$T"
ok "config.plist written. Restart."
echo "   If the boot fails: boot the fallback entry or the rescue USB stick, then: bash $0 restore"
