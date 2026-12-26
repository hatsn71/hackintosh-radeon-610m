#!/bin/bash
# Turns the driver's optional features on and off in OpenCore's config.plist (boot-args), with a
# backup, and installs a newer RembrandtGfx.kext first when a feature needs it.
#
#   bash features.sh status                   installed kext, and which features the boot-args turn on
#   bash features.sh on  FEATURE... [--kext DIR]
#   bash features.sh off FEATURE...
#   bash features.sh restore                  config.plist from before the last change of this script
#
# Features (boot-arg, kext patch that has it):
#   hwcursor   -rmbhwcursor   0071  hardware mouse cursor on the HUBP0/DPP0 cursor block (no recomposite per move;
#                                   0094 fixes a slanted cursor while it grows)
#   wifilog    -rmbwifilog    0071  keep Wi-Fi chatter in /private/var/log/rmb-msgbuf.log (left out by default)
#   gopflip    -rmbgopflip    0038  GPU-composited display flips (on in a normal install)
#   cppc       -rmbcppc-epp   -     MendocinoPowerManagement's CPPC/EPP user client (power-mendocino.sh cppc-on)
#   hdmiout    -rmbhdmiout    0125  HDMI as a second display: plug in and unplug at any time (NVRAM rmb-hdmi-auto=0 turns the
#                                   hotplug off); single-link TMDS up to 165 MHz, monitors as wide as the panel
#   dal        (all of these) 0181  Apple's display core (DAL) drives the panel and HDMI: every feature from daldry to nogop
#   daldry     -rmbdaldry     0095  the DAL can run in a window that records its register writes; needed by dallive and dalfb
#   dallive    -rmbdallive    0133  with daldry: the DAL's mode set and flip reach the panel's pipe; needed by dalfb
#   dalfb      -rmbdalfb      0136  with daldry + dallive: the DAL run happens inside fb 0's enableController (before
#                                   macOS opens the display) and Apple's own fb 0 boot-display state is kept (gopfb off,
#                                   step 1; gopfb still answers macOS)
#   dalfbq     -rmbdalfbq     0140  with dalfb: fb 0's mode questions answered by Apple's own framebuffer (mode 0x2000,
#                                   information, pixel information, detailed timing; one depth, 32 bpp) (gopfb off, step 2)
#   dalfbe     -rmbdalfbe     0144  with dalfbq: fb 0's EDID and detailed timings go to Apple's framebuffer (macOS reads
#                                   the panel's EDID; only timings equal to the boot mode are accepted) (gopfb off, step 3)
#   dalscale   -rmbdalscale   0149  with dalfbe and gopflip: scaled 16:9 resolutions in System Settings (the panel keeps its
#                                   1920x1080 timing, DPP0 enlarges; HDMI unplugged; off = 1920x1080 only; 1600x900 needs
#                                   installer/display-override/install-override.sh too) (gopfb off, step 4)
#   dalvbl     -rmbdalvbl     0152  with dalfb: vblank from the GPU's interrupt through Apple's framebuffer instead of the kext's
#                                   timer thread (gopfb off, step 5)
#   dalpres    -rmbdalpres    0156  with dalfb and gopflip: flips and colours (Night Shift) through Apple's presenter; the kext's
#                                   own flips stay as the way back and for scaled resolutions / HDMI (gopfb off, step 5)
#   daltxni    -rmbdaltxni    0157  with dalvbl: "the picture is shown" ('txni') from the GPU's interrupt once the flip is
#                                   taken, instead of the kext's timer thread (gopfb off, step 5)
#   dalcur     -rmbdalcur     0160  with dalfb: the hardware cursor through Apple's framebuffer and DAL (unscaled, no HDMI mirror;
#                                   otherwise the kext's own cursor, as off) (gopfb off, step 5)
#   dalapt     -rmbdalapt     0162  with dalfb: fb 0's aperture (IOFramebuffer's drawing memory) is Apple's, macOS' screen at
#                                   +16 MB instead of the GOP picture at VRAM +0 (gopfb off, step 5)
#   dalagdc    -rmbdalagdc    0164  with dalfb: AGDC 0x711 (fb 0's scaler) and 0x921 (fb 0's link configuration) answered by
#                                   Apple's AGDC services again (gopfb's when scaled; NVRAM guard) (gopfb off, step 5)
#   dalen      -rmbdalen      0167  with dalfb: the rest of Apple's enableController that is safe: fb 0's AGDC pointer, its
#                                   flags, reportCapabilities' properties (gopfb's IOFBScalerInfo kept) (gopfb off, last step)
#   dalscflip  -rmbdalscflip  0169  with dalscale and dalpres: the flips of a scaled resolution through Apple's presenter too,
#                                   from 2 s after the switch (gopfb off, step 5)
#   dalschdmi  -rmbdalschdmi  0170  with dalscale and hdmiout: scaled resolutions on the panel while HDMI is connected, and HDMI
#                                   plugged in while the panel is scaled (without it the two displays overlap in macOS)
#   dalcursc   -rmbdalcursc   0172  with dalcur and dalscflip: Apple's cursor in a scaled resolution too, from about 2.5 s after
#                                   the switch (gopfb off, step 5)
#   dalhdmi    -rmbdalhdmi    0176  with dalpres, dalscflip and hdmiout: macOS' flips of the HDMI display through Apple's presenter
#                                   (gopfb off, step 5)
#   dalhcur    -rmbdalhcur    0177  with dalhdmi and hwcursor: the HDMI display's cursor through Apple's DAL (gopfb off, step 5)
#   dalbl      -rmbdalbl      0178  with dalpres: the panel's brightness through Apple's DAL (gopfb off, step 5)
#   gopoff     -rmbgopoff     0179  with dalpres: gopfb only before Apple's parts run, at changeovers and in emergencies (step 5)
#   scfast     -rmbscfast     0180  with dalscflip: Apple's flips and cursor do not wait 2 s after a mode switch (step 5)
#   nogop      -rmbnogop      0181  with gopoff: no spare gopfb for what Apple has; what fails is asked of Apple again, if Apple's part
#                                   stops for good the picture stands still until a restart (step 5)
#   gfxcap     rmbgfxcapbatt=1000 0183  GFXCLK DPM maximum capped on battery (MHz; bare or out-of-range = 1400)
#   quiet      -rmbquiet      0188  skip per-event debug logs (passes, cursor images, brightness, stats); errors stay
#   efiboot    -rmbefiboot    0195  with dalfb: fb 0's boot display through Apple's initializeBootDisplay (the kext's emulation is
#                                   the way back when Apple's function declines); not tested on the hardware
#   lenkeys    -rmbnolenkeys  0194  Fn brightness keys of the V14 G4 AMN (ACPI / Lenovo WMI notifies -> F14 / F15); on unless
#                                   this switch is present; rmblenkeys=<down>,<up> names the two WMI key values
#   conhold    -rmbconhold    0201  with dalapt, dalfb, dalpres and gopflip: no black gap in the boot, the firmware's picture stays
#                                   on the panel until WindowServer has one (in the kext since 0196, right since 0201)
#   tickidle   -rmbnotickidle 0243 gopfb's timer thread at 10 Hz instead of 60 while the panel is still and Apple has 'vbl ' and
#                                   'txni' (fewer wakeups at idle); on unless this switch is present
#   smumetrics -rmbsmumetrics 0243 the PMFW's metrics table (socket / core / SOC power, clocks, temperatures) every 2 s, on the
#                                   accelerator as RMBSmuMetrics (ioreg -rc IOAccelerator); read-only, for measuring power
#   agdctrace  -rmbagdctrace -     log the AMD AGDC vendor commands (displaypolicyd, IOPresentment), for debugging only
# Hardware video decode has its own steps: installer/vcn-test.sh. CPU idle: installer/power-mendocino.sh.
# Options: --kext DIR (RembrandtGfx.kext to install when the installed one is older; default the newest
# in ~/Radeon610M-kexts), --efi DISK, --yes.
set -euo pipefail

OCGUID=4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102
BOOTGUID=7C436110-AB2A-4BBB-A880-FE41995C9F82
HERE=$(cd "$(dirname "$0")" && pwd)
BACKUPS=${RADEON610M_BACKUPS:-$HOME/Radeon610M-backup}
STAGED=${RADEON610M_KEXTS:-$HOME/Radeon610M-kexts}

# Every part of Apple's display core, as "on dal" / "off dal"
DAL="daldry dallive dalfb dalfbq dalfbe dalscale dalvbl dalpres daltxni dalcur dalapt dalagdc dalen dalscflip dalschdmi dalcursc dalhdmi dalhcur dalbl gopoff scfast nogop"

feature_arg() {
  case "$1" in
    hwcursor) echo "-rmbhwcursor 71" ;;
    wifilog) echo "-rmbwifilog 71" ;;
    gopflip) echo "-rmbgopflip 38" ;;
    cppc) echo "-rmbcppc-epp 0" ;;
    hdmiout) echo "-rmbhdmiout 125" ;;
    daldry) echo "-rmbdaldry 95" ;;
    dallive) echo "-rmbdallive 133" ;;
    dalfb) echo "-rmbdalfb 136" ;;
    dalfbq) echo "-rmbdalfbq 140" ;;
    dalfbe) echo "-rmbdalfbe 144" ;;
    dalscale) echo "-rmbdalscale 149" ;;
    dalvbl) echo "-rmbdalvbl 152" ;;
    dalpres) echo "-rmbdalpres 156" ;;
    daltxni) echo "-rmbdaltxni 157" ;;
    dalcur) echo "-rmbdalcur 160" ;;
    dalapt) echo "-rmbdalapt 162" ;;
    dalagdc) echo "-rmbdalagdc 164" ;;
    dalen) echo "-rmbdalen 167" ;;
    dalscflip) echo "-rmbdalscflip 169" ;;
    dalschdmi) echo "-rmbdalschdmi 170" ;;
    dalcursc) echo "-rmbdalcursc 172" ;;
    dalhdmi) echo "-rmbdalhdmi 176" ;;
    dalhcur) echo "-rmbdalhcur 177" ;;
    dalbl) echo "-rmbdalbl 178" ;;
    gopoff) echo "-rmbgopoff 179" ;;
    scfast) echo "-rmbscfast 180" ;;
    nogop) echo "-rmbnogop 181" ;;
    gfxcap) echo "rmbgfxcapbatt=1000 183" ;;
    quiet) echo "-rmbquiet 188" ;;
    efiboot) echo "-rmbefiboot 195" ;;
    lenkeys) echo "-rmbnolenkeys 194 1" ;;  # third field 1: the arg turns the feature off
    conhold) echo "-rmbconhold 201" ;;
    tickidle) echo "-rmbnotickidle 243 1" ;;
    smumetrics) echo "-rmbsmumetrics 243" ;;
    agdctrace) echo "-rmbagdctrace 0" ;;
    *) return 1 ;;
  esac
}

MODE=; FEATS=(); NEWKEXT=; EFIDISK=; YES=
while [ $# -gt 0 ]; do
  case "$1" in
    status|on|off|restore) MODE=$1 ;;
    --kext) NEWKEXT=$2; shift ;;
    --efi) EFIDISK=$2; shift ;;
    --yes) YES=1 ;;
    -h|--help) sed -n '2,/^# in ~\/Radeon610M-kexts/p' "$0"; exit 0 ;;
    dal) for d in $DAL; do FEATS+=("$d"); done ;;
    -*) echo "unknown option: $1 (see --help)"; exit 2 ;;
    *) feature_arg "$1" >/dev/null || { echo "unknown feature: $1 (see --help)"; exit 2; }; FEATS+=("$1") ;;
  esac
  shift
done
[ -n "$MODE" ] || { sed -n '2,/^# in ~\/Radeon610M-kexts/p' "$0"; exit 2; }
case "$MODE" in on|off) [ ${#FEATS[@]} -gt 0 ] || { echo "name at least one feature (see --help)"; exit 2; } ;; esac

step() { printf '\n== %s\n' "$*"; }
ok() { printf '   ok  %s\n' "$*"; }
stop() { printf '\nSTOPPED: %s\n' "$*" >&2; exit 1; }
confirm() { [ -n "$YES" ] && return 0; printf '   %s Type YES to continue: ' "$1"; read -r R; [ "$R" = YES ] || stop "cancelled, nothing written."; }

MP=; MOUNTED=
cleanup() { [ -n "$MOUNTED" ] && diskutil unmount "$MP" >/dev/null 2>&1 || true; }
trap cleanup EXIT

step "OpenCore EFI partition"
if [ -z "$EFIDISK" ]; then
  BP=$(nvram "$OCGUID:boot-path" 2>/dev/null | cut -f2- || true)
  EFIDISK=$(printf '%s' "$BP" | grep -Eio 'GPT,[0-9A-F-]{36}' | head -1 | cut -c5- || true)
  [ -n "$EFIDISK" ] || stop "could not find the OpenCore EFI. Pass --efi diskXsY (see: diskutil list)."
fi
INFO=$(diskutil info "$EFIDISK") || stop "diskutil does not recognize '$EFIDISK'."
DEV=$(printf '%s\n' "$INFO" | sed -n 's/^ *Device Identifier: *//p')
PUUID=$(printf '%s\n' "$INFO" | sed -n 's/^ *Disk \/ Partition UUID: *//p')
MP=$(printf '%s\n' "$INFO" | sed -n 's/^ *Mount Point: *//p')
if [ -z "$MP" ]; then
  echo "   mounting $DEV (asks for the administrator password)"
  sudo diskutil mount "$DEV" >/dev/null || stop "could not mount $DEV."
  MOUNTED=1; MP=$(diskutil info "$DEV" | sed -n 's/^ *Mount Point: *//p')
fi
OC=$MP/EFI/OC; CONFIG=$OC/config.plist; KEXT=$OC/Kexts/RembrandtGfx.kext
[ -f "$CONFIG" ] || stop "there is no EFI/OC/config.plist on $DEV."
ok "OpenCore at $OC"

label_num() {  # "kext patch 00NN" -> NN (0 if unknown)
  local l; l=$(strings "$1/Contents/MacOS/RembrandtGfx" 2>/dev/null | grep -Eo 'kext patch 0[0-9]+' | head -1 | grep -Eo '[0-9]+$' || true)
  echo "$((10#${l:-0}))"
}
get_args() { /usr/libexec/PlistBuddy -c "Print :NVRAM:Add:$BOOTGUID:boot-args" "$CONFIG" 2>/dev/null || true; }
has() { local a; for a in $1; do [ "${a%%=*}" = "${2%%=*}" ] && return 0; done; return 1; }  # any value of name=value
state() {  # $1 = 1 when the feature's arg switches it off, $3 = the kext that has it
  if [ "$1" = 1 ]; then [ "$HAVE" -ge "$3" ] || { echo "not in this kext"; return; }; has "$ARGS" "$2" && echo off || echo on; else has "$ARGS" "$2" && echo on || echo off; fi
}

ARGS=$(get_args)
HAVE=$(label_num "$KEXT")
step "Now"
echo "   RembrandtGfx.kext: kext patch $(printf '%04d' "$HAVE")"
for f in hwcursor wifilog gopflip cppc hdmiout $DAL gfxcap quiet efiboot lenkeys conhold tickidle smumetrics agdctrace; do
  read -r a n inv <<<"$(feature_arg $f)"
  case "$a" in *=*) for x in $ARGS; do [ "${x%%=*}" != "${a%%=*}" ] || a=$x; done ;; esac  # show the value that is set
  printf '   %-10s %-18s %s\n' "$f" "$a" "$(state "${inv:-0}" "$a" "$n")"
done
echo "   (video decode: bash $HERE/vcn-test.sh status; CPU idle: bash $HERE/power-mendocino.sh status)"
[ "$MODE" = status ] && exit 0

if [ "$MODE" = restore ]; then
  B=$(ls -1d "$BACKUPS"/features-*/ 2>/dev/null | sort | tail -1 || true)
  [ -n "$B" ] && [ -f "$B/config.plist" ] || stop "no backup of this script in $BACKUPS."
  confirm "Put back the config.plist (and kext) from $B?"
  sudo cp "$B/config.plist" "$CONFIG"
  [ -d "$B/RembrandtGfx.kext" ] && sudo rm -rf "$KEXT" && sudo ditto "$B/RembrandtGfx.kext" "$KEXT"
  ok "restored. Restart."; exit 0
fi

NEED=0; NEW=$ARGS
for f in "${FEATS[@]}"; do
  read -r a n inv <<<"$(feature_arg "$f")"
  ON=$MODE
  if [ "${inv:-0}" = 1 ]; then  # an off switch: 'on' takes the arg out, 'off' puts it in
    if [ "$MODE" = on ]; then ON=off; else ON=on; fi
  fi
  if [ "$ON" = on ]; then
    case "$a" in *=*) NEW=$(for x in $NEW; do [ "${x%%=*}" = "${a%%=*}" ] || printf '%s ' "$x"; done) ;; esac  # another value of it goes
    has "$NEW" "$a" || NEW="$NEW $a"
  else
    NEW=$(for x in $NEW; do [ "${x%%=*}" = "${a%%=*}" ] || printf '%s ' "$x"; done)
  fi
  if [ "$MODE" = on ] && [ "$n" -gt "$NEED" ]; then NEED=$n; fi  # only a feature switched on needs the kext that has it
done
NEW=$(echo $NEW)

INSTALL=
if [ "$HAVE" -lt "$NEED" ]; then
  if [ -z "$NEWKEXT" ]; then
    NEWKEXT=$(ls -1d "$STAGED"/0[0-9][0-9][0-9]/RembrandtGfx.kext 2>/dev/null | sort | tail -1 || true)
  fi
  [ -n "$NEWKEXT" ] && [ "$(label_num "$NEWKEXT")" -ge "$NEED" ] ||
    stop "these features need kext patch $(printf '%04d' "$NEED") or newer; installed: $(printf '%04d' "$HAVE"). Pass --kext."
  INSTALL=$NEWKEXT
  echo "   will install $NEWKEXT (kext patch $(printf '%04d' "$(label_num "$NEWKEXT")"))"
fi
echo "   new boot-args: $NEW"
[ "$NEW" = "$ARGS" ] && [ -z "$INSTALL" ] && { ok "nothing to change"; exit 0; }
confirm "Write config.plist${INSTALL:+ and install the kext}?"

D=$BACKUPS/features-$(date +%Y%m%d-%H%M%S)
mkdir -p "$D"; cp "$CONFIG" "$D/config.plist"; printf '%s\n' "$PUUID" > "$D/efi-disk"
[ -n "$INSTALL" ] && ditto "$KEXT" "$D/RembrandtGfx.kext"
cmp -s "$CONFIG" "$D/config.plist" || stop "the backup does not match. Nothing was written."
ok "backup: $D"
if [ -n "$INSTALL" ]; then
  sudo rm -rf "$KEXT"; sudo ditto "$INSTALL" "$KEXT"
  cmp -s "$INSTALL/Contents/MacOS/RembrandtGfx" "$KEXT/Contents/MacOS/RembrandtGfx" || stop "the copied kext does not match. Run: bash $0 restore"
  ok "RembrandtGfx.kext installed (kext patch $(printf '%04d' "$(label_num "$KEXT")"))"
fi
sudo /usr/libexec/PlistBuddy -c "Set :NVRAM:Add:$BOOTGUID:boot-args $NEW" "$CONFIG"
plutil -lint "$CONFIG" >/dev/null || stop "config.plist no longer parses! Run: bash $0 restore"
ok "boot-args written. Restart."
echo "   If the boot fails: boot the fallback entry or the rescue USB stick, then: bash $0 restore"
