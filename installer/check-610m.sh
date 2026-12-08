#!/bin/bash
# After a restart, checks whether the Radeon 610M driver came up. Read-only; changes nothing.
#   bash check-610m.sh
set -u
OK=0; FAIL=0
ok() { printf '   ok     %s\n' "$*"; OK=$((OK + 1)); }
fail() { printf '   FAIL   %s\n' "$*"; FAIL=$((FAIL + 1)); }

echo "== Radeon 610M: post-boot check"
ARGS=$(sysctl -n kern.bootargs)
case " $ARGS " in
  *" rmbstage=3 "*) ok "boot-args include rmbstage=3" ;;
  *) fail "boot-args without rmbstage=3 ($ARGS): this boot did not come from the EFI with the driver" ;;
esac
if kmutil showloaded --list-only 2>/dev/null | grep -q RembrandtGfx; then ok "RembrandtGfx loaded"
else fail "RembrandtGfx is not loaded"; fi
if kmutil showloaded --list-only 2>/dev/null | grep -q 'as.vit9696.Lilu'; then ok "Lilu loaded"
else fail "Lilu is not loaded"; fi
if ioreg -c IOAccelerator 2>/dev/null | grep -q IOAccelerator; then ok "GPU accelerator present (ioreg -c IOAccelerator)"
else fail "ioreg -c IOAccelerator is empty: no acceleration"; fi
MET=$(system_profiler SPDisplaysDataType 2>/dev/null | sed -n 's/^ *Metal Support: *//p' | head -1)
if [ -n "$MET" ]; then ok "Metal: $MET"; else fail "macOS reports no Metal support"; fi
LOG=/private/var/log/rmb-msgbuf.log
if [ -r "$LOG" ]; then
  P=$(grep -o 'kext patch [0-9a-z]*' "$LOG" | tail -1)
  [ -n "$P" ] && ok "driver log: $P"
fi
echo
if [ $FAIL -eq 0 ]; then echo "All good: $OK checks passed."
else echo "$FAIL check(s) failed. Open an issue with the output above and the file $LOG (if it exists)."; exit 1; fi
