#!/bin/bash
# One look at everything after a boot: kext, boot-args, hardware cursor, disk log, CPU idle module,
# VCN hang guard, a hardware video decode test, and (on battery) the power draw. Changes nothing,
# except --encode, which also runs one hardware H.264 encode (VCN0Enc, not tested before: it can hang
# VCN; the 0070 guard should keep that to one GPU restart).
#   bash tools/morning-check.sh [--encode] [--watts SECONDS]
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
L=/private/var/log/rmb-msgbuf.log
VT=${VT_DIR:-$HOME/Radeon610M-kexts/vt-test}
ENCODE=; WATTS=30
while [ $# -gt 0 ]; do
  case "$1" in --encode) ENCODE=1 ;; --watts) WATTS=$2; shift ;; -h|--help) sed -n '2,6p' "$0"; exit 0 ;; esac
  shift
done
sec() { printf '\n== %s\n' "$*"; }
boot() { local n; n=$(grep -a -n "disklog: new boot" "$L" | tail -1 | cut -d: -f1); tail -n +"${n:-1}" "$L"; }

sec "System"
sw_vers -productVersion | sed 's/^/   macOS /'; uptime | sed 's/^/  /'
ls -t /Library/Logs/DiagnosticReports/*.panic 2>/dev/null | head -1 | sed 's/^/   newest panic report: /'
echo "   boot-args (rmb): $(nvram boot-args 2>/dev/null | tr ' \t' '\n\n' | grep -E '^-?rmb' | tr '\n' ' ')"

sec "RembrandtGfx"
B=$(boot)
printf '%s\n' "$B" | grep -aEo "kext patch 0[0-9]*( \([^)]*\))?, built [A-Za-z0-9 :]*" | head -1 | sed 's/^/   /'
printf '%s\n' "$B" | grep -a -E "RembrandtGfx: (hwcursor|vcnguard: on|mmhubcfg: on|vcndecode: VCN ready)" | sed -E 's/^.*RembrandtGfx: /   /' | cut -c1-170 | head -12
printf '%s\n' "$B" | grep -a -E "disklog: alive" | tail -1 | sed -E 's/^.*disklog/   disklog/'
printf '%s\n' "$B" | grep -a -c -E "GPURestartSignaled" | sed 's/^/   GPU restarts this boot: /'
ioreg -lw0 2>/dev/null | grep -o '"IOFBCursorInfo" = ([^)]*)' | head -1 | sed 's/^/   /' | cut -c1-120

sec "CPU idle (MendocinoPowerManagement)"
if [ -x /usr/local/bin/mendocino-pmctl ]; then
  echo "   (needs the administrator password)"
  sudo /usr/local/bin/mendocino-pmctl 2>&1 | head -3 | sed 's/^/   /'
  sudo /usr/local/bin/mendocino-pmctl 2>&1 | awk 'NR>4 && NF>8 {e+=$2; h+=$4; m+=$5; c2+=$7; ns+=$9} END {printf "   all CPUs: entries %d, HLT %d, MWAIT %d, C2 %d (%.1f s in C2)\n", e, h, m, c2, ns/1e9}'
else
  echo "   mendocino-pmctl not installed"
fi

sec "Hardware video decode"
if [ -x "$VT/vt-decode-test" ] || swiftc -O -o "$VT/vt-decode-test" "$HERE/vt-decode-test.swift" 2>/dev/null; then
  for c in h264 hevc; do
    [ -f "$VT/clip-$c.mov" ] || "$VT/vt-decode-test" gen "$VT/clip-$c.mov" $c >/dev/null
    printf '   %-5s ' $c; perl -e 'alarm 30; exec @ARGV' "$VT/vt-decode-test" decode "$VT/clip-$c.mov" 2>&1 | grep -E "decoded|error" | head -1
  done
  if [ -n "$ENCODE" ]; then
    printf '   encode '; perl -e 'alarm 30; exec @ARGV' "$VT/vt-decode-test" encode "$VT/enc-h264.mov" h264 2>&1 | tail -1
    [ -f "$VT/enc-h264.mov" ] && { printf '   check  '; "$VT/vt-decode-test" decode "$VT/enc-h264.mov" sw 2>&1 | tail -1; }
    boot | grep -a -c GPURestartSignaled | sed 's/^/   GPU restarts after encode: /'
  fi
else
  echo "   vt-decode-test not built (needs swiftc)"
fi

sec "Power draw"
if pmset -g batt | grep -q discharging; then
  echo "   sampling ${WATTS} s on battery (keep the machine idle)"
  t=0; n=0; end=$((SECONDS + WATTS))
  while [ $SECONDS -lt $end ]; do
    a=$(ioreg -rn AppleSmartBattery -w0 | grep -o '"InstantAmperage" = [0-9-]*' | grep -o '[0-9-]*$'); v=$(ioreg -rn AppleSmartBattery -w0 | grep -o '"Voltage" = [0-9]*' | grep -o '[0-9]*$')
    w=$(python3 -c "a=int('$a'); a=a-2**64 if a>2**63 else a; print(-a*int('$v')/1e6)"); t=$(python3 -c "print($t+$w)"); n=$((n+1)); sleep 2
  done
  python3 -c "print('   average %.2f W over %d samples' % ($t/$n, $n))"
else
  echo "   on AC power: unplug the charger to measure"
fi
