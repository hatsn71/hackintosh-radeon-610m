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
#                                                   set the idle boot-arg (-rmbpmidle-c1 by default); from 0.4.3 it
#                                                   syncs the TSCs once at boot and after a wake, so AmdTscSync and
#                                                   CpuTscSync are disabled too (disable turns AmdTscSync back on)
#   bash power-mendocino.sh disable                 back to AMDRyzenCPUPowerManagement + SMCAMDProcessor
#   bash power-mendocino.sh restore                 put back the config.plist from the newest backup of this script
#   bash power-mendocino.sh cppc-on [--profile P | --epp N | --ac N --batt M]
#                                                   CPPC autonomous mode + an EPP profile at every boot: adds
#                                                   -rmbcppc-epp (features.sh) and a LaunchDaemon that runs
#                                                   'mendocino-pmctl --cppc-auto' and '--cppc-profile P', and
#                                                   re-applies P when the EPP changed (a wake). P: efficiency,
#                                                   balanced-efficiency (default), balanced, performance;
#                                                   or --epp N, any EPP 0 (performance) .. 255 (efficiency),
#                                                   e.g. 224 between balanced-efficiency (192) and efficiency;
#                                                   or --ac N --batt M: EPP N on AC power, EPP M on battery
#                                                   (the runner follows 'pmset -g batt' every 60 s)
#   bash power-mendocino.sh cppc-off                remove the LaunchDaemon and -rmbcppc-epp (CPPC stays on
#                                                   until the next boot: ENABLE is write-once)
#   bash power-mendocino.sh cppc-status             what the CPU reports (mendocino-pmctl --cppc-status)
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

MODE=status; EFIDISK=; CONFIG=; YES=; IDLE=c1; PMKEXT=; PROFILE=balanced-efficiency; EPPAC=; EPPBATT=
while [ $# -gt 0 ]; do
  case "$1" in
    status|enable|disable|restore|cppc-on|cppc-off|cppc-status) MODE=$1 ;;
    --profile) PROFILE=$2; shift ;;
    --epp) PROFILE=$2; shift ;;
    --ac) EPPAC=$2; shift ;;
    --batt) EPPBATT=$2; shift ;;
    --mode) IDLE=$2; shift ;;
    --kext) PMKEXT=$2; shift ;;
    --efi) EFIDISK=$2; shift ;;
    --config) CONFIG=$2; shift ;;
    --yes) YES=1 ;;
    -h|--help) sed -n '2,33p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1 (see --help)"; exit 2 ;;
  esac
  shift
done
case "$IDLE" in c1|c2|hlt) ;; *) echo "--mode must be c1, c2 or hlt"; exit 2 ;; esac
case "$PROFILE" in
  efficiency|balanced-efficiency|balanced|performance) ;;
  [0-9]|[0-9][0-9]|[0-9][0-9][0-9]) [ "$PROFILE" -le 255 ] || { echo "--epp must be 0..255"; exit 2; }; PROFILE=$((10#$PROFILE)) ;;
  *) echo "--profile must be efficiency, balanced-efficiency, balanced or performance (or --epp 0..255)"; exit 2 ;;
esac
if [ -n "$EPPAC" ] || [ -n "$EPPBATT" ]; then
  [ -n "$EPPAC" ] && [ -n "$EPPBATT" ] || { echo "--ac and --batt go together"; exit 2; }
  for v in "$EPPAC" "$EPPBATT"; do case "$v" in [0-9]|[0-9][0-9]|[0-9][0-9][0-9]) [ "$v" -le 255 ] || { echo "--ac/--batt must be 0..255"; exit 2; } ;; *) echo "--ac/--batt must be 0..255"; exit 2 ;; esac; done
  EPPAC=$((10#$EPPAC)); EPPBATT=$((10#$EPPBATT))
fi

step() { printf '\n== %s\n' "$*"; }
ok() { printf '   ok  %s\n' "$*"; }
warn() { printf '   WARNING  %s\n' "$*"; }
stop() { printf '\nSTOPPED: %s\n' "$*" >&2; exit 1; }
confirm() {
  [ -n "$YES" ] && return 0
  printf '   %s Type YES to continue: ' "$1"; read -r R; [ "$R" = YES ] || stop "cancelled, nothing written."
}

[ "$(uname -s)" = Darwin ] || stop "this script runs on macOS."

# ---------------------------------------------------------------- CPPC (no EFI needed except the boot-arg)
CTL=/usr/local/bin/mendocino-pmctl
LABEL=com.local.mendocino-cppc
DAEMON=/Library/LaunchDaemons/$LABEL.plist
RUNNER=/usr/local/libexec/mendocino-cppc.sh
MARKERDIR=/Library/PrivilegedHelperTools/com.hkvm.mendocino-telemetry
case "$MODE" in
  cppc-status)
    [ -x "$CTL" ] || stop "$CTL is missing (build third_party/mendocino/MendocinoPowerManagement and install build/mendocino-pmctl there)."
    sudo "$CTL" --cppc-status; R=$?
    [ -f "$DAEMON" ] && echo "   daemon: $DAEMON ($(sed -n 's/.*--profile-\([a-z0-9-]*\).*/\1/p' "$DAEMON" | head -1))" || echo "   daemon: not installed"
    exit $R ;;
  cppc-on)
    [ -x "$CTL" ] || stop "$CTL is missing (build third_party/mendocino/MendocinoPowerManagement and install build/mendocino-pmctl there)."
    if [ -n "$EPPAC" ]; then
      step "CPPC + EPP $EPPAC on AC, EPP $EPPBATT on battery, at every boot"
    else
      step "CPPC + EPP profile '$PROFILE' at every boot"
    fi
    bash "$HERE/features.sh" on cppc ${YES:+--yes} || stop "could not add -rmbcppc-epp."
    T=$(mktemp -d /tmp/mendocino-cppc.XXXXXX)
    cat > "$T/runner" <<'SH'
#!/bin/sh
# Installed by power-mendocino.sh cppc-on. CPPC autonomous mode (write-once ENABLE, min 16, max 166,
# desired 0) through MendocinoPowerManagement's checks, then the EPP profile given as $1, re-applied
# when the EPP the CPU reports is not the profile's any more (firmware restores it on a wake).
# $1 may also be a number 0..255: that EPP value itself (mendocino-pmctl --cppc-epp). With $2 and $3
# (both): $2 is the EPP on AC power, $3 the EPP on battery ('pmset -g batt'); both follow the power
# source and the reported EPP (a wake restores the firmware's EPP, the loop puts the profile back).
P=${1:-balanced-efficiency}
AC=$2 BATT=$3
CTL=/usr/local/bin/mendocino-pmctl
case "$P" in
  performance) W=0; A="--cppc-profile $P" ;; balanced) W=128; A="--cppc-profile $P" ;;
  balanced-efficiency) W=192; A="--cppc-profile $P" ;; efficiency) W=255; A="--cppc-profile $P" ;;
  *[!0-9]*|'') P=balanced-efficiency; W=192; A="--cppc-profile $P" ;;
  *) W=$P; P="EPP $P"; A="--cppc-epp $W" ;;
esac
SRC() { pmset -g batt 2>/dev/null | sed -n "s/.*drawing from '\\(.*\\)'.*/\\1/p"; }
EPP() { "$CTL" --cppc-status 2>/dev/null | awk 'NR > 2 && NF > 11 {print $12}' | sort -u | tr '\n' ' '; }
if [ -n "$AC" ] && [ -n "$BATT" ]; then
  W=$AC; A="--cppc-epp $W"; S=$(SRC); [ "$S" = "Battery Power" ] && { W=$BATT; A="--cppc-epp $W"; }
  P="EPP AC $AC / batt $BATT"
fi
i=0; until "$CTL" --cppc-status >/dev/null 2>&1 || [ $i -ge 60 ]; do i=$((i + 1)); sleep 2; done
echo "$(date '+%F %T') boot: $("$CTL" --cppc-auto 2>&1 | tail -1)"
"$CTL" $A >/dev/null 2>&1 && echo "$(date '+%F %T') $P ($W) applied" ||
  echo "$(date '+%F %T') $P NOT applied: $("$CTL" --cppc-status 2>&1 | head -1)"
LAST=$(SRC)
while sleep 60; do
  S=$(SRC)
  if [ -n "$AC" ] && [ -n "$BATT" ] && [ "$S" != "$LAST" ]; then
    W=$AC; A="--cppc-epp $W"; [ "$S" = "Battery Power" ] && { W=$BATT; A="--cppc-epp $W"; }
    LAST=$S
    "$CTL" $A >/dev/null 2>&1 && echo "$(date '+%F %T') power source '$S': EPP $W applied" ||
      echo "$(date '+%F %T') power source '$S': EPP $W NOT applied: $("$CTL" --cppc-status 2>&1 | head -1)"
    continue
  fi
  E=$(EPP)
  [ "$E" = "$W " ] && continue
  "$CTL" --cppc-auto >/dev/null 2>&1  # an S3 wake leaves CPPC off (kext 0.4.6 lets it be enabled again); no-op when on
  "$CTL" $A >/dev/null 2>&1 && echo "$(date '+%F %T') EPP was '$E', $P ($W) re-applied" ||
    echo "$(date '+%F %T') EPP is '$E', $P ($W) NOT re-applied: $("$CTL" --cppc-status 2>&1 | head -1)"
done
SH
    if [ -n "$EPPAC" ]; then
      ARGS="<string>$PROFILE</string><string>$EPPAC</string><string>$EPPBATT</string>"
      MPMLABEL="--profile-epp-ac-$EPPAC-batt-$EPPBATT"
    else
      ARGS="<string>$PROFILE</string>"
      MPMLABEL="--profile-$PROFILE"
    fi
    cat > "$T/plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key><string>$LABEL</string>
	<key>ProgramArguments</key><array><string>/bin/sh</string><string>$RUNNER</string>$ARGS</array>
	<key>EnvironmentVariables</key><dict><key>MPM_PROFILE</key><string>$MPMLABEL</string></dict>
	<key>RunAtLoad</key><true/>
	<key>KeepAlive</key><true/>
	<key>ThrottleInterval</key><integer>60</integer>
	<key>ProcessType</key><string>Background</string>
	<key>StandardOutPath</key><string>/var/log/mendocino-cppc.log</string>
	<key>StandardErrorPath</key><string>/var/log/mendocino-cppc.log</string>
</dict>
</plist>
PL
    plutil -lint "$T/plist" >/dev/null || stop "the LaunchDaemon plist does not parse."
    sudo launchctl bootout system/$LABEL 2>/dev/null || true
    # mendocino-pmctl --cppc-auto only acts with this root-owned opt-in marker (autoConfigurationEnabled).
    sudo mkdir -p "$MARKERDIR" && sudo chown root:wheel /Library/PrivilegedHelperTools "$MARKERDIR" &&
      sudo chmod 755 "$MARKERDIR" && sudo touch "$MARKERDIR/enable-cppc-auto" && sudo chown root:wheel "$MARKERDIR/enable-cppc-auto" &&
      sudo chmod 644 "$MARKERDIR/enable-cppc-auto" || stop "could not write the --cppc-auto opt-in marker in $MARKERDIR."
    sudo mkdir -p /usr/local/libexec
    sudo install -m 755 -o root -g wheel "$T/runner" "$RUNNER"
    sudo install -m 644 -o root -g wheel "$T/plist" "$DAEMON"
    rm -rf "$T"
    if [ -n "$EPPAC" ]; then
      ok "LaunchDaemon $LABEL installed (EPP $EPPAC on AC, $EPPBATT on battery, log /var/log/mendocino-cppc.log)"
    else
      ok "LaunchDaemon $LABEL installed (profile $PROFILE, log /var/log/mendocino-cppc.log)"
    fi
    if sudo "$CTL" --cppc-status >/dev/null 2>&1; then
      sudo launchctl bootstrap system "$DAEMON" && ok "daemon started now"
    else
      ok "it starts at the next boot (this boot has no -rmbcppc-epp yet). Restart."
    fi
    exit 0 ;;
  cppc-off)
    step "Remove the CPPC daemon and -rmbcppc-epp"
    sudo launchctl bootout system/$LABEL 2>/dev/null || true
    sudo rm -f "$DAEMON" "$RUNNER" "$MARKERDIR/enable-cppc-auto"
    sudo rmdir "$MARKERDIR" 2>/dev/null || true
    ok "daemon removed (CPPC stays on until the next boot: ENABLE is write-once)"
    bash "$HERE/features.sh" off cppc ${YES:+--yes} || true
    exit 0 ;;
esac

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
  # Without its TSC sync (0.4.3) and with AmdTscSync disabled below, the cores' TSCs would stay apart.
  grep -q MendocinoTscSyncBoot "$PMKEXT/Contents/MacOS/MendocinoPowerManagement" ||
    stop "$PMKEXT is older than 0.4.3 and does not sync the TSCs. Build the one in third_party/mendocino."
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
TSC = ('AmdTscSync.kext', 'CpuTscSync.kext')  # MendocinoPowerManagement 0.4.3 syncs the TSCs itself
c = plistlib.load(open(src, 'rb'))
ka = c['Kernel']['Add']
nv = c.setdefault('NVRAM', {}).setdefault('Add', {}).setdefault(BOOT, {})
args = nv.get('boot-args', '').split()
def show():
    for e in ka:
        b = e.get('BundlePath', '')
        if b in AMD + TSC + ('MendocinoPowerManagement.kext', 'Lilu.kext'):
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
                   'Comment': 'MendocinoPowerManagement 0.4.7 (CPU idle C1/C2, TSC sync), instead of AMDRyzenCPUPowerManagement and AmdTscSync',
                   'Enabled': True, 'ExecutablePath': 'Contents/MacOS/MendocinoPowerManagement', 'MaxKernel': '',
                   'MinKernel': '24.6.0', 'PlistPath': 'Contents/Info.plist'})
    for e in ka:
        if e.get('BundlePath') in AMD + TSC: e['Enabled'] = False
    args = [a for a in args if a not in IDLE] + ['-rmbpmidle-' + idle]
elif action == 'disable':
    for e in ka:
        if e.get('BundlePath') == 'MendocinoPowerManagement.kext': e['Enabled'] = False
        if e.get('BundlePath') in AMD + ('AmdTscSync.kext',): e['Enabled'] = True  # the TSCs need syncing without it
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
