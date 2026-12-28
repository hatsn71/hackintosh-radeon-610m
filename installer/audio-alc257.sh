#!/bin/bash
# Audio of the Lenovo V14 G4 AMN (Realtek ALC257 on the Ryzen HD Audio controller 1022:15e3) with
# SimpleHDA already in the EFI. Why these settings: docs/porte-610m/AUDIO.md.
#
#   bash audio-alc257.sh status     what config.plist and this boot use (default)
#   bash audio-alc257.sh install    add AppleALC 1.9.8 next to SimpleHDA, layout 11, a codec that goes to D1 instead
#                                   of D3 when idle, and the speaker amplifier's automatic power-down off
#   bash audio-alc257.sh codec      after a restart: read the codec's state (reads only). Run it once while the
#                                   sound works and once when it is gone; each run is saved in ~/audio-codec-*.txt
#   bash audio-alc257.sh mic        the clicks in the microphone: patch the AppleHDA inside SimpleHDA.kext 1.0.3
#   bash audio-alc257.sh mic-undo   take that patch out again
#   bash audio-alc257.sh undo       remove AppleALC again and put the audio boot-args from before 'install' back
#
# Options: --efi DISK (default: the partition OpenCore booted from), --config FILE (work on a copy),
#          --zip FILE (AppleALC-1.9.8-RELEASE.zip already downloaded), --yes (do not ask).
set -euo pipefail

OCGUID=4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102
BOOTGUID=7C436110-AB2A-4BBB-A880-FE41995C9F82
KEY=":NVRAM:Add:$BOOTGUID:boot-args"
PB=/usr/libexec/PlistBuddy
BACKUPS=${RADEON610M_BACKUPS:-$HOME/Radeon610M-backup}
CACHE=$HOME/Radeon610M-kexts/AppleALC-1.9.8
URL=https://github.com/acidanthera/AppleALC/releases/download/1.9.8/AppleALC-1.9.8-RELEASE.zip
SHA=d4d36cd2da7863cf7cbfcb0892d45c08457f4f4ddd065a073dd010e46bd63bcb
# AppleALC takes the layout from alcid, SimpleHDA from shdaid; alcverbs=1 lets 'codec' read the codec.
AUDIO_ARGS="shdaid=11 alcid=11 alcverbs=1"
# HDAConfigDefault entry of ALC257 layout 11 in the 1.9.8 release, and the verbs added to it: coefficient
# 0x10 = 0x0020, bit 9 (automatic EAPD) clear, as Linux does in alc_fill_eapd_coef(). At boot and on a wake.
ENTRY=151
COEF=0205001002040020
# Power state AppleHDA puts the codec in when it counts no users: D1 instead of D3. After a wake it miscounts and
# would switch the codec off under a running stream, 30 s after another engine (the microphone) stopped.
# Not 0: AppleHDA refuses D0 -> D0 as an error, which loses the internal microphone and leaves the speaker pin in D3.
AFGLOW=01000000
# AppleHDA converts the microphone's ring up to the position the controller reports, but on AMD the last frames before it
# are not in memory yet. The patch stops 32 frames earlier, as Linux does (AMD_FIFO_SIZE). Two functions
# (convertInputSamples_StereoToStereo_32 and _16), each "from to": the call that reads the position, and the code that
# replaces the function's two assertion messages (padded differently, so that each occurs once and can be undone).
MIC_PATCH="
0f84df0400004489c34189cf4989d5418b01488945b0498b064c89f7ff90380a0000 0f84c70400004489c34189cf4989d5418b01488945b0e8b70400000f1f8000000000
488d3d7e9f0600488d3525a606004531e4bab90a0000eb16488d3d669f0600488d350da606004531e4baba0a000031c0 4531e4ebe950498b064c89f7ff90380a000083e8207312890424498b064c89f7ff90480b000003042459c39090909090
0f84de0300004489c34189cf4989d5418b01488945b0498b064c89f7ff90380a0000 0f84c60300004489c34189cf4989d5418b01488945b0e8b60300000f1f8000000000
488d3d4d9b0600488d35f4a106004531e4ba320a0000eb16488d3d359b0600488d35dca106004531e4ba330a000031c0 4531e4ebe950498b064c89f7ff90380a000083e8207312890424498b064c89f7ff90480b000003042459c3cccccccccc
"

MODE=status; EFIDISK=; CONFIG=; ZIP=; YES=
while [ $# -gt 0 ]; do
  case "$1" in
    status|install|codec|mic|mic-undo|undo) MODE=$1 ;;
    --efi) EFIDISK=$2; shift ;;
    --config) CONFIG=$2; shift ;;
    --zip) ZIP=$2; shift ;;
    --yes) YES=1 ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1 (see --help)"; exit 2 ;;
  esac
  shift
done

step() { printf '\n== %s\n' "$*"; }
ok() { printf '   ok  %s\n' "$*"; }
stop() { printf '\nSTOPPED: %s\n' "$*" >&2; exit 1; }
confirm() {
  [ -n "$YES" ] && return 0
  printf '   %s Type YES to continue: ' "$1"; read -r R; [ "$R" = YES ] || stop "cancelled, nothing written."
}
[ "$(uname -s)" = Darwin ] || stop "this script runs on macOS."

# ---------------------------------------------------------------- codec state (no EFI needed)
if [ "$MODE" = codec ]; then
  ALC=$CACHE/alc-verb
  [ -x "$ALC" ] || stop "$ALC is missing: run 'install' first."
  ioreg -rc ALCUserClientProvider | grep -q ALCUserClientProvider || stop "AppleALC is not loaded with alcverbs=1. Restart after 'install'."
  OUT=$HOME/audio-codec-$(date +%Y%m%d-%H%M%S).txt
  rd() { printf '%-34s %s\n' "$1" "$("$ALC" -q "$2" "$3" "$4" 2>&1 | tail -1)"; }
  coef() { "$ALC" -q 0x20 0x500 "$1" >/dev/null; rd "coef $1" 0x20 0xc00 0; }
  {
    date; sysctl -n kern.waketime
    echo "speaker engine running: $(ioreg -rc AppleHDAEngineOutput -d 1 | grep '"IOAudioEngineState"' | tr -d ' |\n')"
    rd "codec power (0 = on, 3 = off)" 0x01 0xf05 0
    rd "DAC 0x02 power" 0x02 0xf05 0
    rd "DAC 0x02 stream (0 = none)" 0x02 0xf06 0
    rd "DAC 0x02 volume, bit 7 = mute" 0x02 0xb00 0xa000
    rd "speaker 0x14 power" 0x14 0xf05 0
    rd "speaker 0x14 output (0x40 = on)" 0x14 0xf07 0
    rd "speaker 0x14 amp (0x02 = EAPD on)" 0x14 0xf0c 0
    rd "speaker 0x14 mute (0x80 = muted)" 0x14 0xb00 0xa000
    rd "jack 0x21 (bit 31 = plugged)" 0x21 0xf09 0
    rd "mic 0x12 boost (0 = 0 dB, 3 = max)" 0x12 0xb00 0x2000
    for c in 0x10 0x36 0x46; do coef $c; done
  } | tee "$OUT"
  ! grep -q '"IOAudioEngineState"=0' "$OUT" || echo "   !!  nothing is playing on the speakers: these are the values of a sleeping codec. Play something and run it again."
  ok "saved in $OUT"
  exit 0
fi

# ---------------------------------------------------------------- where the config is
MP=; MOUNTED=; SUDO=sudo; TMP=$(mktemp -d /tmp/audio-alc257.XXXXXX)
cleanup() { rm -rf "$TMP"; [ -n "$MOUNTED" ] && sudo diskutil unmount "$MP" >/dev/null 2>&1 || true; }
trap cleanup EXIT
if [ -n "$CONFIG" ]; then
  [ -f "$CONFIG" ] || stop "$CONFIG does not exist."
  SUDO=
else
  step "OpenCore EFI partition"
  [ -n "$EFIDISK" ] || EFIDISK=$(nvram "$OCGUID:boot-path" 2>/dev/null | grep -Eio 'GPT,[0-9A-F-]{36}' | head -1 | cut -c5- || true)
  [ -n "$EFIDISK" ] || stop "could not find the OpenCore EFI. Pass --efi diskXsY (see: diskutil list)."
  INFO=$(diskutil info "$EFIDISK") || stop "diskutil does not recognize '$EFIDISK'."
  printf '%s\n' "$INFO" | grep -Eq 'Partition Type: +EFI' || stop "$EFIDISK is not an EFI partition."
  MP=$(printf '%s\n' "$INFO" | sed -n 's/^ *Mount Point: *//p')
  if [ -z "$MP" ]; then
    echo "   mounting $EFIDISK (asks for the administrator password)"
    sudo diskutil mount "$EFIDISK" >/dev/null || stop "could not mount $EFIDISK."
    MOUNTED=1
    MP=$(diskutil info "$EFIDISK" | sed -n 's/^ *Mount Point: *//p')
  fi
  CONFIG=$MP/EFI/OC/config.plist
  [ -f "$CONFIG" ] || stop "there is no EFI/OC/config.plist on $EFIDISK ($MP)."
  ok "$CONFIG"
fi
KEXTS=$(dirname "$CONFIG")/Kexts

# ---------------------------------------------------------------- helpers; every edit is made on $NEW
NEW=$TMP/config.plist
cp "$CONFIG" "$NEW"
kext_index() {  # index of a BundlePath in Kernel > Add, empty when absent
  local i=0 b
  while b=$("$PB" -c "Print :Kernel:Add:$i:BundlePath" "$NEW" 2>/dev/null); do
    [ "$b" = "$1" ] && { echo $i; return; }
    i=$((i + 1))
  done
}
is_audio_arg() { case "$1" in shdaid=*|alcid=*|alcverbs=*) return 0 ;; esac; return 1; }
audio_args() { local a o=; for a in $1; do is_audio_arg "$a" && o="$o $a"; done; echo "${o# }"; }
with_audio_args() {  # boot-args $1 with its audio arguments replaced by $2
  local a o=; for a in $1; do is_audio_arg "$a" || o="$o $a"; done; o="$o $2"; echo "${o# }"
}
ARGS=$("$PB" -c "Print $KEY" "$NEW")
ALCI=$(kext_index AppleALC.kext)

step "Now"
echo "   config.plist:  $(audio_args "$ARGS"), AppleALC $([ -n "$ALCI" ] && echo "at Kernel > Add > $ALCI" || echo "not listed")"
echo "   this boot:     $(audio_args "$(sysctl -n kern.bootargs)"), $(ioreg -d 1 -k SimpleHDAALCProvider -r -n Root -w0 | sed -n 's/.*"SimpleHDAALCProvider" = "\(.*\)"/layout data from \1/p')"
[ "$MODE" = status ] && exit 0

write_config() {
  plutil -lint "$NEW" >/dev/null || stop "the edited config.plist does not parse, nothing written."
  $SUDO cp "$NEW" "$CONFIG"
  cmp -s "$NEW" "$CONFIG" || stop "config.plist was not written completely! Copy it back from $BACKUPS."
}

case "$MODE" in
  mic|mic-undo)
    BIN=$KEXTS/SimpleHDA.kext/Contents/MacOS/SimpleHDA
    [ -f "$BIN" ] || stop "SimpleHDA.kext is not in this EFI."
    step "Microphone patch"
    [ "$MODE" = mic ] && REVERSE=0 || REVERSE=1
    # All four places must be there exactly once, or nothing is written.
    RC=0
    MIC_PATCH=$MIC_PATCH perl -0777 -e '
      my ($in, $out, $rev) = @ARGV; open(F, "<:raw", $in) or die; my $b = <F>; my ($todo, $done) = (0, 0); my @p;
      for (grep { /\S/ } split /\n/, $ENV{MIC_PATCH}) {
        my ($f, $t) = map { pack "H*", $_ } split; ($f, $t) = ($t, $f) if $rev; die if length $f != length $t;
        my $i = index $b, $f; if ($i >= 0 && index($b, $f, $i + 1) < 0) { $todo++; push @p, [$i, $t] }
        elsif (index($b, $t) >= 0) { $done++ } }
      exit 3 if $done == 4; exit 4 if $todo != 4;
      substr($b, $_->[0], length $_->[1]) = $_->[1] for @p;
      open(O, ">:raw", $out) or die; print O $b; close O or die' "$BIN" "$TMP/SimpleHDA" $REVERSE || RC=$?
    case $RC in
      0) ;;
      3) ok "nothing to do, SimpleHDA.kext is already in that state."; exit 0 ;;
      4) stop "this SimpleHDA.kext does not have the code of version 1.0.3, nothing written." ;;
      *) stop "the patch failed ($RC), nothing written." ;;
    esac
    confirm "Writes SimpleHDA.kext (after a backup)."
    B=$BACKUPS/audio-mic-$(date +%Y%m%d-%H%M%S); mkdir -p "$B"; cp "$BIN" "$B/SimpleHDA"
    cmp -s "$BIN" "$B/SimpleHDA" || stop "the backup is not complete, nothing written."
    ok "backup: $B"
    $SUDO cp "$TMP/SimpleHDA" "$BIN"
    cmp -s "$TMP/SimpleHDA" "$BIN" || { $SUDO cp "$B/SimpleHDA" "$BIN"; stop "SimpleHDA.kext was not written completely; the backup was put back."; }
    ok "done. Restart."
    ;;
  install)
    [ -n "$(kext_index SimpleHDA.kext)" ] && [ -d "$KEXTS/SimpleHDA.kext" ] || stop "SimpleHDA.kext is not in this EFI; AppleALC needs it on macOS 26."
    LILU=$(kext_index Lilu.kext); [ -n "$LILU" ] || stop "Lilu.kext is not in Kernel > Add."

    step "AppleALC 1.9.8"
    if [ -z "$ZIP" ]; then ZIP=$TMP/AppleALC.zip; curl -fsSL -o "$ZIP" "$URL" || stop "download failed: $URL"; fi
    [ "$(shasum -a 256 "$ZIP" | cut -d' ' -f1)" = "$SHA" ] || stop "$ZIP is not the official AppleALC-1.9.8-RELEASE.zip (sha256 differs)."
    unzip -q "$ZIP" 'AppleALC.kext/*' alc-verb -d "$TMP"
    INFOP=$TMP/AppleALC.kext/Contents/Info.plist
    E=":IOKitPersonalities:as.vit9696.AppleALC:HDAConfigDefault:$ENTRY"
    [ "$("$PB" -c "Print $E:CodecID" "$INFOP")/$("$PB" -c "Print $E:LayoutID" "$INFOP")" = "$((0x10ec0257))/11" ] ||
      stop "entry $ENTRY is not ALC257 layout 11."
    for k in ConfigData WakeConfigData; do
      P="IOKitPersonalities.as\\.vit9696\\.AppleALC.HDAConfigDefault.$ENTRY.$k"
      HEX=$(plutil -extract "$P" raw -o - "$INFOP" | base64 -D | xxd -p | tr -d '\n')
      plutil -replace "$P" -data "$(printf '%s%s' "$HEX" "$COEF" | xxd -r -p | base64)" "$INFOP"
    done
    plutil -replace "IOKitPersonalities.as\\.vit9696\\.AppleALC.HDAConfigDefault.$ENTRY.AFGLowPowerState" \
      -data "$(printf %s "$AFGLOW" | xxd -r -p | base64)" "$INFOP"
    plutil -lint "$INFOP" >/dev/null || stop "AppleALC's Info.plist does not parse after the edit."
    ok "checksum ok, verbs $COEF and AFGLowPowerState $AFGLOW set in layout 11"

    NEWARGS=$(with_audio_args "$ARGS" "$AUDIO_ARGS")
    if [ -z "$ALCI" ]; then
      I=$((LILU + 1)); A=":Kernel:Add:$I"
      "$PB" -c "Add $A dict" -c "Add $A:Arch string x86_64" -c "Add $A:BundlePath string AppleALC.kext" \
        -c "Add $A:Comment string AppleALC 1.9.8, ALC257 layout 11 (audio-alc257.sh)" -c "Add $A:Enabled bool true" \
        -c "Add $A:ExecutablePath string Contents/MacOS/AppleALC" -c "Add $A:MaxKernel string" \
        -c "Add $A:MinKernel string 25.0.0" -c "Add $A:PlistPath string Contents/Info.plist" "$NEW"
    else
      "$PB" -c "Set :Kernel:Add:$ALCI:Enabled true" "$NEW"
    fi
    "$PB" -c "Set $KEY $NEWARGS" "$NEW"

    step "Install"
    echo "   audio boot-args: $(audio_args "$ARGS")  ->  $AUDIO_ARGS"
    confirm "Writes AppleALC.kext and config.plist (after a backup)."
    B=$BACKUPS/audio-$(date +%Y%m%d-%H%M%S); mkdir -p "$B"; cp "$CONFIG" "$B/config.plist"
    # Only the state without AppleALC is what 'undo' goes back to, not a second 'install'.
    [ -n "$ALCI" ] || audio_args "$ARGS" > "$B/audio-args"
    ok "backup: $B"
    mkdir -p "$CACHE"; cp "$TMP/alc-verb" "$CACHE/"; chmod +x "$CACHE/alc-verb"
    $SUDO rm -rf "$KEXTS/AppleALC.kext"; $SUDO cp -R "$TMP/AppleALC.kext" "$KEXTS/"
    cmp -s "$INFOP" "$KEXTS/AppleALC.kext/Contents/Info.plist" &&
      cmp -s "$TMP/AppleALC.kext/Contents/MacOS/AppleALC" "$KEXTS/AppleALC.kext/Contents/MacOS/AppleALC" ||
      stop "AppleALC.kext was not copied completely; config.plist is unchanged."
    write_config
    ok "installed. Restart."
    ;;
  undo)
    F=$(ls -1 "$BACKUPS"/audio-*/audio-args 2>/dev/null | sort | tail -1 || true)
    [ -n "$F" ] || stop "no backup of this script in $BACKUPS."
    [ -z "$ALCI" ] || "$PB" -c "Delete :Kernel:Add:$ALCI" "$NEW"
    "$PB" -c "Set $KEY $(with_audio_args "$ARGS" "$(cat "$F")")" "$NEW"
    step "Undo"
    echo "   audio boot-args: $(audio_args "$ARGS")  ->  $(cat "$F")"
    confirm "Removes AppleALC.kext and writes config.plist; nothing else in it changes."
    write_config
    $SUDO rm -rf "$KEXTS/AppleALC.kext"
    ok "undone. Restart."
    ;;
esac
