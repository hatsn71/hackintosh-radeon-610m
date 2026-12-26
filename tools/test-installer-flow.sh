#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 Roger Luft <https://github.com/RLuf>
# Part of the Radeon 610M macOS port: https://github.com/RLuf/hackintosh-radeon-610m-sequoia
#
# Changed by hatsn71 (2026-12-26): macOS Tahoe 26, --update, a stand-in for `defaults`.
#
# Tests the whole flow of installer/install-610m.sh on a made-up machine: card detection and refusal,
# the macOS build on record, the hooks check, both EFI backups, --apply, the post-boot check and --undo;
# and the one-command flow: the EFI partition found without the boot-path variable, the copy of the VFCT
# table found when macOS does not publish it, the run as root, the restart offer and the check that runs
# by itself at the first login after the restart (after-restart.sh).
# macOS commands (ioreg, diskutil, nvram, sw_vers, sysctl, ditto, kmutil...) are stand-ins and the
# EFI partition is a folder. Runs on Linux or macOS and touches nothing outside a temporary folder.
#   bash tools/test-installer-flow.sh
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
command -v python3 >/dev/null || { echo "this test needs python3"; exit 2; }
mkdir -p "$T/bin" "$T/home" "$T/pkg/installer" "$T/esp/EFI/OC/Kexts/Lilu.kext" "$T/pkg/RembrandtGfx.kext/Contents/MacOS"
cp -R "$ROOT"/installer/. "$T/pkg/installer/"
I=$T/pkg/installer/install-610m.sh
echo "kext binary stand-in" > "$T/pkg/RembrandtGfx.kext/Contents/MacOS/RembrandtGfx"

# a config.plist with Lilu enabled, and a made-up VFCT holding a minimal video BIOS of the 1002:1506
python3 -I - "$T" <<'PY'
import plistlib, struct, sys
t = sys.argv[1]
plistlib.dump({"Kernel": {"Add": [{"BundlePath": "Lilu.kext", "Enabled": True}]}, "NVRAM": {"Add": {}}},
              open(t + "/esp/EFI/OC/config.plist", "wb"))
rom = bytearray(1024)
rom[0:2] = b"\x55\xaa"; rom[2] = 2
struct.pack_into("<H", rom, 0x18, 0x40)                       # PCIR
rom[0x40:0x44] = b"PCIR"; struct.pack_into("<HH", rom, 0x44, 0x1002, 0x1506); rom[0x55] = 0x80
struct.pack_into("<H", rom, 0x48, 0x60)                       # ATOM ROM header
rom[0x64:0x68] = b"ATOM"; struct.pack_into("<H", rom, 0x80, 0x100)   # master data table
struct.pack_into("<H", rom, 0x100, 0x40)
rom[0x21] = -sum(rom) & 0xFF
vfct = bytearray(52 + 4) + struct.pack("<IIIHHHHII", 0, 0, 0, 0x1002, 0x1506, 0, 0, 0xC1, len(rom)) + rom
vfct[0:4] = b"VFCT"; struct.pack_into("<I", vfct, 4, len(vfct)); struct.pack_into("<I", vfct, 52, 56)
open(t + "/vfct.bin", "wb").write(vfct)
open(t + "/acpi.txt", "w").write('+-o AppleACPIPlatformExpert  <class AppleACPIPlatformExpert>\n    {\n      "ACPI Tables" = {"VFCT"=<%s>}\n    }\n' % vfct.hex())
PY

registry() { # registry VENDOR DEVICE REVISION [extra property line]: writes the IOService text ioreg prints
  cat > "$T/service.txt" <<X
+-o Root  <class IORegistryEntry, id 0x100000100>
  +-o PCI0@0  <class IOACPIPlatformDevice, id 0x100000110, registered>
  | {
  |   "_UID" = "1"
  |   "compatible" = <"PNP0A08">
  | }
  | +-o GPP0@8,1  <class IOPCIDevice, id 0x100000120, registered>
  |   | {
  |   |   "vendor-id" = <22100000>
  |   |   "device-id" = <b9140000>
  |   |   "class-code" = <00040600>
  |   | }
  |   +-o GFX0@0  <class IOPCIDevice, id 0x100000130, registered>
  |       {
  |         "vendor-id" = <$1>
  |         "device-id" = <$2>
  |         "revision-id" = <$3>
  |         "class-code" = <00000300>
${4:+  |         $4}
  |       }
X
}
mk() { printf '#!/bin/bash\n%s\n' "$2" > "$T/bin/$1"; chmod +x "$T/bin/$1"; }
mk uname '[ "$1" = -s ] && echo Darwin || { [ "$1" = -r ] && echo 24.6.0 || /usr/bin/uname "$@"; }'
mk sw_vers "[ \"\$1\" = -buildVersion ] && cat '$T/build' || cat '$T/version'"
mk sysctl "case \"\$*\" in *kern.boottime*) echo \"{ sec = \$(cat '$T/boot'), usec = 0 } Tue Dec 22 10:00:00 2026\" ;; *kern.bootargs*) cat '$T/bootargs' ;; esac"
mk ioreg "case \"\$*\" in *AppleACPIPlatformExpert*) cat '$T/acpi.txt' ;; '-r -c IOAccelerator -d 1 -w0') cat '$T/accel' '$T/plug' ;; *IOAccelerator*) cat '$T/accel' ;; *) cat '$T/service.txt' ;; esac"
mk nvram "[ -e '$T/no-boot-path' ] && exit 1; printf '4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102:boot-path\tPciRoot(0x0)/Pci(0x2,0x4)/HD(1,GPT,11111111-2222-3333-4444-555555555555,0x800,0x200000)/\\\\EFI\\\\OC\\\\OpenCore.efi\n'"
mk diskutil 'T='"$T"'
case "$1" in
  list) cat "$T/disklist" ;;
  mount) [ ! -f "$T/mpwill-$2" ] || cp "$T/mpwill-$2" "$T/mp-$2"; echo "$2" >> "$T/mounted" ;;
  unmount) echo "$2" >> "$T/unmounted" ;;
  info)
    if [ "$2" = / ]; then echo "   APFS Physical Store:       $(cat "$T/physical")"; exit 0; fi
    d=$2; case "$d" in disk*) ;; *) d=disk0s1 ;; esac
    printf "   Device Identifier:         %s\n   Partition Type:            EFI\n   Disk / Partition UUID:     %s\n   Device Location:           Internal\n   Mount Point:               %s\n" \
      "$d" "$(cat "$T/uuid-$d" 2>/dev/null || echo 11111111-2222-3333-4444-555555555555)" "$(cat "$T/mp-$d" 2>/dev/null)" ;;
esac'
efi_line() { printf '   %s:                        EFI EFI                     209.7 MB   %s\n' "$1" "$2"; }
{ echo "/dev/disk0 (internal, physical):"; efi_line 1 disk0s1; echo "   2:                 Apple_APFS Container disk1         255.0 GB   disk0s2"; } > "$T/disklist"
echo "$T/esp" > "$T/mp-disk0s1"; echo disk0s2 > "$T/physical"; : > "$T/mounted"; : > "$T/unmounted"
mk id "case \"\$1\" in -u) cat '$T/uid' ;; *) /usr/bin/id \"\$@\" ;; esac"
mk stat "[ \"\$1\" = -f ] && cat '$T/console-user' || /usr/bin/stat \"\$@\""
mk dscl "echo \"NFSHomeDirectory: $T/userhome\""
mk chown "echo \"\$*\" >> '$T/chowned'"
mk osascript "echo \"\$*\" >> '$T/osascript'; exit \$(cat '$T/osascript-rc')"
mk shutdown "echo \"\$*\" >> '$T/shutdown'"
mk open "echo \"\$*\" >> '$T/opened'"
echo 501 > "$T/uid"; echo tester > "$T/console-user"; echo 0 > "$T/osascript-rc"; : > "$T/chowned"; : > "$T/osascript"; : > "$T/shutdown"; : > "$T/opened"
mk sudo 'exec "$@"'
mk defaults "[ \"\$1\" = read ] && { cat '$T/gva' 2>/dev/null; exit; }; echo \"\$*\" >> '$T/defaults'; echo 1 > '$T/gva'"
mk ditto 'mkdir -p "$2" && cp -R "$1/." "$2/"'
mk kmutil "cat '$T/loaded'"
mk system_profiler "cat '$T/metal'"
mk curl 'echo "the test must not download anything" >&2; exit 1'
mk df "[ -e '$T/esp-full' ] && printf 'Filesystem 1024-blocks Used Available Capacity Mounted\n/dev/disk0s1 1046528 1046000 528 100%% x\n' || printf 'Filesystem 1024-blocks Used Available Capacity Mounted\n/dev/disk0s1 1046528 760000 286528 73%% x\n'"
command -v shasum >/dev/null || mk shasum 'shift 2; sha256sum "$@"'
cat > "$T/hooks.py" <<X
#!/usr/bin/env python3
import sys
print("-- hooks stand-in")
sys.exit(int(open("$T/hooks-rc").read()))
X

PASS=0; FAIL=0
check() { if eval "$2"; then PASS=$((PASS + 1)); echo "   ok    $1"; else FAIL=$((FAIL + 1)); echo "   FAIL  $1"; fi; }
run() { OUT=$(env -u SUDO_USER HOME="$T/home" PATH="$T/bin:$PATH" bash "$I" "$@" 2>&1 <<< "${ANSWER:-YES}"); RC=$?; }
has() { printf '%s' "$OUT" | grep -q -- "$1"; }
state() { find "$T/esp" -type f | sort | xargs cksum | cksum; }
echo 15.8.1 > "$T/version"; echo 24H32 > "$T/build"; echo 1000 > "$T/boot"; echo 0 > "$T/hooks-rc"
echo "-v keepsyms=1" > "$T/bootargs"; : > "$T/loaded"; : > "$T/accel"; : > "$T/metal"; : > "$T/plug"
BEFORE=$(state); ORIG=$(cksum < "$T/esp/EFI/OC/config.plist")

echo "== cards with no driver here are refused"
for card in "02100000 81160000 c1000000:680M" "86800000 a0460000 00000000:Intel" "de100000 801b0000 a1000000:Nvidia" "02100000 bf150000 c1000000:Phoenix"; do
  registry ${card%%:*}; run --apply --gpu-path 'PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)'
  check "${card##*:}: refused with exit code 3, even with --gpu-path and --apply" '[ $RC = 3 ] && has "REFUSED" && has "Nothing was written"'
done
check "the EFI is as it was" '[ "$(state)" = "$BEFORE" ]'
has "Phoenix" && has "UNSUPPORTED"; check "the list names the card and why" '[ $? = 0 ]'

echo "== 610M revision with no boot on record"
registry 02100000 06150000 c3000000
run; check "plain check goes on and warns" '[ $RC = 0 ] && has "revision c3" && has "Nothing was written to the EFI"'
run --apply; check "--apply is refused" '[ $RC = 3 ] && has "add --unverified-revision"'
check "the EFI is as it was" '[ "$(state)" = "$BEFORE" ]'

echo "== 610M revision C1, macOS build on record: plain check"
registry 02100000 06150000 c1000000
run
check "card listed as supported" 'has "1002:1506 rev c1  AMD Radeon 610M (Mendocino): SUPPORTED"'
check "build on record, no hooks step" 'has "macOS build 24H32: on record" && ! has "== Driver hooks"'
check "path, ROM and the changes are shown" 'has "GPU path: PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)" && has "ROM ready" && has "added RembrandtGfx.kext"'
check "nothing written" '[ $RC = 0 ] && [ "$(state)" = "$BEFORE" ] && [ ! -e "$T/home/Radeon610M-backup" ]'

echo "== macOS build not on record"
echo 15.9 > "$T/version"; echo 24Z999 > "$T/build"   # a build that is not in gpus.json
run; check "no hooks tool: warns and goes on" '[ $RC = 0 ] && has "== Driver hooks on macOS 15.9 (24Z999)" && has "no measured boot on record"'
echo 1 > "$T/hooks-rc"; run --apply --hooks-check "$T/hooks.py"
check "hooks tool fails: refused, EFI as it was" '[ $RC = 3 ] && has "would not come up on this build" && [ "$(state)" = "$BEFORE" ]'
echo 0 > "$T/hooks-rc"; run --hooks-check "$T/hooks.py"
check "hooks tool passes: goes on" '[ $RC = 0 ] && has "every point the driver hooks exists on this build"'

echo "== --apply"
ANSWER=no run --apply --hooks-check "$T/hooks.py"
check "anything but YES cancels, EFI as it was" '[ $RC = 1 ] && has "cancelled" && [ "$(state)" = "$BEFORE" ]'
run --apply --hooks-check "$T/hooks.py"
B=$(ls -1d "$T/home/Radeon610M-backup"/[0-9]*/ 2>/dev/null | tail -1)
check "finishes" '[ $RC = 0 ] && has "Done. The driver is in the EFI" && has "Not restarted"'
check "backup in the home folder equals the EFI from before" '[ -n "$B" ] && [ "$(cd "$B" && find EFI -type f | sort | xargs cksum | cksum)" = "$(cd "$T/esp" && find EFI/OC -type f ! -path "*RembrandtGfx*" ! -name config.plist | sort | xargs cksum | cksum)" ] || cmp -s "$B/EFI/OC/Kexts/Lilu.kext/../../config.plist" "$T/esp/EFI/OC-backup-610m/config.plist"'
check "second copy inside the EFI partition, with the old config and a note" 'cmp -s "$B/EFI/OC/config.plist" "$T/esp/EFI/OC-backup-610m/config.plist" && grep -q "rename EFI/OC" "$T/esp/EFI/OC-backup-610m/README-610M.txt"'
check "kext copied and config.plist changed" '[ -f "$T/esp/EFI/OC/Kexts/RembrandtGfx.kext/Contents/MacOS/RembrandtGfx" ] && ! cmp -s "$B/EFI/OC/config.plist" "$T/esp/EFI/OC/config.plist"'
python3 -I -c 'import plistlib,sys; c=plistlib.load(open(sys.argv[1],"rb")); a=c["Kernel"]["Add"]; assert [e["BundlePath"] for e in a]==["Lilu.kext","RembrandtGfx.kext"]; assert "rmbstage=3" in c["NVRAM"]["Add"]["7C436110-AB2A-4BBB-A880-FE41995C9F82"]["boot-args"]; assert "PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)" in c["DeviceProperties"]["Add"]' "$T/esp/EFI/OC/config.plist" 2>/dev/null
check "config.plist has the kext after Lilu, the card properties and the boot-args" '[ $? = 0 ]'
check "record of the installation written" 'grep -q "^boot=1000$" "$T/home/Radeon610M-backup/last-install" && grep -q "^gpu=1002:1506 rev c1$" "$T/home/Radeon610M-backup/last-install"'

echo "== after --apply"
run; check "same boot: says to restart and stays a plain check" '[ $RC = 0 ] && has "has not been restarted yet" && has "Nothing was written to the EFI"'
echo 2000 > "$T/boot"   # restarted; the driver did not come up
run; check "after the restart, driver not up: post-boot check fails and points to --undo" '[ $RC = 1 ] && has "post-boot check" && has "RembrandtGfx is not loaded" && has "--undo"'
check "the result is recorded" 'grep -q "^checked=.* result=failed$" "$T/home/Radeon610M-backup/last-install"'
run; check "next run with no options is the plain check again" 'has "== Machine" && ! has "post-boot check"'
# the driver came up: registry as OpenCore presents it (device-id 73ff), kexts loaded, Metal reported
registry 02100000 ff730000 c1000000 '"ATY,bin_image" = <55aa>'
echo "rmbstage=3 -rmbfbstubs" > "$T/bootargs"; printf 'com.rluf.RembrandtGfx\nas.vit9696.Lilu\n' > "$T/loaded"
echo "+-o X <class IOAccelerator>" > "$T/accel"; echo "      Metal Support: Metal 3" > "$T/metal"
run --check; check "--check with the driver up: all good" '[ $RC = 0 ] && has "All good"'
echo "      Metal: Supported" > "$T/metal"
run --check; check "no Metal driver in the registry: the system_profiler line as 15.8.5 prints it is accepted" '[ $RC = 0 ] && has "ok    Metal: Supported"'
echo "      Metal: Not Supported" > "$T/metal"
run --check; check "system_profiler reports Metal as not supported: fails" '[ $RC = 1 ] && has "macOS reports Metal as: Not Supported"'
: > "$T/metal"
run --check; check "neither source reports Metal: fails" '[ $RC = 1 ] && has "no Metal driver declared by the accelerator"'
NESTED='      "IOCompatibilityProperties" = {"Entries"=({"MetalPluginName"="AGXMetalA12","IOClass"="AGXAccelerator"})}'
echo "$NESTED" > "$T/plug"
run --check; check "MetalPluginName only inside a dictionary of another entry: not taken as this GPU's driver, fails" '[ $RC = 1 ] && has "no Metal driver declared by the accelerator" && ! has AGXMetalA12'
{ echo '    {'; echo '      "MetalPluginName" = "AMDRadeonX6000MTLDriver"'; echo "$NESTED"; echo '    }'; } > "$T/plug"
run --check; check "Metal driver in the registry, no system_profiler line (another language or version): passes" '[ $RC = 0 ] && has "Metal driver declared by the accelerator: AMDRadeonX6000MTLDriver" && ! has AGXMetalA12'
echo "      Metal Support: Metal 3" > "$T/metal"
run --check; check "both sources: passes and shows both" '[ $RC = 0 ] && has "AMDRadeonX6000MTLDriver (system_profiler: Metal 3)"'
echo "      Metal: Not Supported" > "$T/metal"
run --check; check "Metal driver in the registry but system_profiler reports not supported: fails" '[ $RC = 1 ] && has "macOS reports Metal as: Not Supported (Metal driver in the registry: AMDRadeonX6000MTLDriver)"'
echo "      Metal Support: Metal 3" > "$T/metal"
run; check "the installed 610M (shown as 73ff) is still recognized" 'has "1002:1506 rev c1" && has "SUPPORTED" && has "updated RembrandtGfx.kext"'

echo "== a second --apply, and no room in the EFI partition"
run --apply --hooks-check "$T/hooks.py"
check "the copy from before the driver is kept in the EFI partition" '[ $RC = 0 ] && has "EFI/OC-backup-610m kept" && [ "$(cksum < "$T/esp/EFI/OC-backup-610m/config.plist")" = "$ORIG" ]'
touch "$T/esp-full"; rm -rf "$T/esp/EFI/OC-backup-610m"
run --apply --hooks-check "$T/hooks.py"
check "no room: warns, keeps the home backup and installs" '[ $RC = 0 ] && has "no room for a second copy" && [ ! -e "$T/esp/EFI/OC-backup-610m" ]'
rm -f "$T/esp-full"

echo "== --undo"
WITH=$(cksum < "$T/esp/EFI/OC/config.plist")
run --undo
check "after three --apply, EFI/OC is back to the state from before the driver; record gone" '[ $RC = 0 ] && has "EFI/OC restored" && [ "$(cksum < "$T/esp/EFI/OC/config.plist")" = "$ORIG" ] && [ "$ORIG" != "$WITH" ] && [ ! -e "$T/home/Radeon610M-backup/last-install" ]'
run --apply --hooks-check "$T/hooks.py"
mv "$T/home/Radeon610M-backup" "$T/home/moved-away"
run --undo
check "with no backup in the home folder, restores from the copy in the EFI partition" '[ $RC = 0 ] && has "copy inside the EFI partition" && [ "$(cksum < "$T/esp/EFI/OC/config.plist")" = "$ORIG" ] && [ ! -e "$T/esp/EFI/OC/README-610M.txt" ] && [ ! -e "$T/esp/EFI/OC.old" ]'
rm -rf "$T/esp/EFI/OC-backup-610m"; run --undo
check "with no backup anywhere, says so and leaves EFI/OC alone" '[ $RC = 1 ] && has "there is no backup in" && [ "$(cksum < "$T/esp/EFI/OC/config.plist")" = "$ORIG" ]'

echo "== the EFI partition, when OpenCore does not say which one it started from"
touch "$T/no-boot-path"
run; check "one EFI partition with OpenCore: found and used" '[ $RC = 0 ] && has "looking at the EFI partitions" && has "disk0s1: OpenCore is here" && has "disk0s1 mounted at"'
mkdir -p "$T/esp2/EFI/BOOT"; echo "$T/esp2" > "$T/mpwill-disk2s1"; echo 22222222-2222-3333-4444-555555555555 > "$T/uuid-disk2s1"
{ echo "/dev/disk2 (external, physical):"; efi_line 1 disk2s1; } >> "$T/disklist"
run; check "a closed EFI partition with no OpenCore is opened, left aside and closed again" '[ $RC = 0 ] && has "opening disk2s1" && has "disk2s1: no OpenCore" && grep -qx disk2s1 "$T/mounted" && grep -qx disk2s1 "$T/unmounted" && ! grep -qx disk0s1 "$T/unmounted"'
mkdir -p "$T/esp2/EFI/OC"; cp "$T/esp/EFI/OC/config.plist" "$T/esp2/EFI/OC/"
run; check "two with OpenCore: the one on the disk this macOS runs from, with a warning" '[ $RC = 0 ] && has "using disk0s1, on the same disk as this macOS" && has "disk0s1 mounted at"'
: > "$T/physical"
run --apply; check "two with OpenCore and no way to tell: stops, names both and asks for --efi; nothing written" '[ $RC = 1 ] && has "more than one EFI partition has OpenCore: disk0s1 disk2s1" && has "--efi disk0s1" && [ "$(cksum < "$T/esp/EFI/OC/config.plist")" = "$ORIG" ]'
run --efi disk0s1; check "--efi settles it" '[ $RC = 0 ] && has "disk0s1 mounted at" && ! has "looking at the EFI partitions"'
rm -rf "$T/esp2/EFI/OC"; mv "$T/esp/EFI/OC" "$T/esp/EFI/OC-away"
run; check "no EFI partition with OpenCore: stops and says so" '[ $RC = 1 ] && has "no EFI partition of this Mac has OpenCore"'
mv "$T/esp/EFI/OC-away" "$T/esp/EFI/OC"; rm -f "$T/no-boot-path" "$T/mp-disk2s1"; echo disk0s2 > "$T/physical"
{ echo "/dev/disk0 (internal, physical):"; efi_line 1 disk0s1; } > "$T/disklist"

echo "== the VFCT table, when macOS does not publish it"
registry 02100000 06150000 c1000000
cp "$T/acpi.txt" "$T/acpi.keep"; printf '+-o AppleACPIPlatformExpert  <class AppleACPIPlatformExpert>\n    {\n    }\n' > "$T/acpi.txt"
run; check "no copy anywhere: stops and says how to get one and where to leave it" '[ $RC = 1 ] && has "no copy of it was found" && has "sudo cat /sys/firmware/acpi/tables/VFCT" && has "Downloads"'
run --vfct "$T/nowhere.bin"; check "--vfct with a file that does not exist: stops" '[ $RC = 1 ] && has "nowhere.bin does not exist"'
mkdir -p "$T/home/Downloads" "$T/esp/SysReport/ACPI"; echo "not a table" > "$T/home/Downloads/VFCT-other.bin"; cp "$T/vfct.bin" "$T/esp/SysReport/ACPI/VFCT-1.aml"
run; check "a file that is not the table is left aside; the one OpenCore dumped to the EFI partition is used" '[ $RC = 0 ] && has "VFCT-other.bin: not a VFCT table" && has "copy of the VFCT table found: $T/esp/SysReport/ACPI/VFCT-1.aml" && has "video BIOS of the 1002:1506 inside it" && has "ROM ready"'
rm -rf "$T/esp/SysReport"; cp "$T/vfct.bin" "$T/home/Downloads/VFCT.bin"
run --apply; check "--apply with the copy from Downloads; the table is kept with the backups" '[ $RC = 0 ] && has "copy of the VFCT table found: $T/home/Downloads/VFCT.bin" && cmp -s "$T/vfct.bin" "$T/home/Radeon610M-backup/VFCT.bin"'
rm -f "$T/home/Downloads"/VFCT*
registry 02100000 ff730000 c1000000 '"ATY,bin_image" = <55aa>'
run; check "next time the table kept with the backups is found" '[ $RC = 0 ] && has "copy of the VFCT table found: $T/home/Radeon610M-backup/VFCT.bin"'
cp "$T/acpi.keep" "$T/acpi.txt"

echo "== one command: install, restart, and the check that runs by itself"
AG=$T/home/Library/LaunchAgents/io.github.rluf.radeon610m.check.plist; TOOL=$T/home/Radeon610M-backup/tool
after() { OUT=$(env -u SUDO_USER HOME="$T/home" PATH="$T/bin:$PATH" RADEON610M_WAIT_TRIES=0 bash "$TOOL/after-restart.sh" "$AG" 2>&1); RC=$?; }
report() { ls -1 "$T/home/Radeon610M-backup"/after-restart-*.txt 2>/dev/null | tail -1; }
check "the earlier --apply left the LaunchAgent, pointing at the copy of the tools kept with the backups" 'grep -q "<string>$TOOL/after-restart.sh</string>" "$AG" && grep -q "<key>RunAtLoad</key><true/>" "$AG" && for f in install-610m.sh check-610m.sh after-restart.sh radeon610m.py gpus.json; do [ -f "$TOOL/$f" ] || exit 1; done'
python3 -I -c 'import plistlib,sys; p=plistlib.load(open(sys.argv[1],"rb")); assert p["Label"]=="io.github.rluf.radeon610m.check" and p["ProgramArguments"][0]=="/bin/bash" and len(p["ProgramArguments"])==3' "$AG"
check "the LaunchAgent is a valid property list" '[ $? = 0 ]'
ANSWER=$'YES\nYES' run --apply
check "YES to the restart question: restarts through System Events, after the EFI was written" '[ $RC = 0 ] && has "Restarting." && grep -q "System Events" "$T/osascript" && [ ! -s "$T/shutdown" ]'
echo 1 > "$T/osascript-rc"; ANSWER=$'YES\nYES' run --apply
check "System Events refuses: restarts with shutdown -r" '[ $RC = 0 ] && grep -q -- "-r now" "$T/shutdown"'
echo 0 > "$T/osascript-rc"; : > "$T/osascript"; : > "$T/shutdown"
ANSWER=$'YES\n' run --apply
check "Enter to the restart question: nothing restarts, and the text says what comes next" '[ $RC = 0 ] && has "Not restarted" && has "a report opens on the screen" && has "$TOOL/install-610m.sh --undo" && [ ! -s "$T/osascript" ] && [ ! -s "$T/shutdown" ]'
after; check "login with no restart in between: the check stays for the next start" '[ $RC = 0 ] && [ -f "$AG" ] && [ -z "$(report)" ]'
echo 5000 > "$T/boot"; after
check "first login after the restart, driver up: report saved and opened, result recorded, LaunchAgent gone" '[ $RC = 0 ] && [ ! -e "$AG" ] && grep -q "All good" "$(report)" && grep -q "The driver came up" "$(report)" && grep -q -- "-e $(report)" "$T/opened" && grep -q "^checked=.* result=ok$" "$T/home/Radeon610M-backup/last-install"'
N=$(ls -1 "$T/home/Radeon610M-backup"/after-restart-*.txt | wc -l); after
check "it runs once: a second call writes no other report" '[ $RC = 0 ] && [ "$(ls -1 "$T/home/Radeon610M-backup"/after-restart-*.txt | wc -l)" = "$N" ]'
run --apply; echo 6000 > "$T/boot"; : > "$T/loaded"; rm -f "$T/home/Radeon610M-backup"/after-restart-*.txt; after
check "driver not up: the report says so and gives the way back from the kept copy" '[ $RC = 1 ] && grep -q "RembrandtGfx is not loaded" "$(report)" && grep -q "bash $TOOL/install-610m.sh --undo" "$(report)" && grep -q "result=failed$" "$T/home/Radeon610M-backup/last-install"'
printf 'com.rluf.RembrandtGfx\nas.vit9696.Lilu\n' > "$T/loaded"
run --apply; echo 7000 > "$T/boot"; run
check "checked by hand after the restart: the scheduled check is cancelled" 'has "post-boot check" && [ ! -e "$AG" ]'
run --apply --no-auto-check
check "--no-auto-check: no LaunchAgent, and the text gives the command for the check" '[ $RC = 0 ] && [ ! -e "$AG" ] && has "$TOOL/install-610m.sh --check" && ! has "a report opens on the screen"'
run --apply; check "(LaunchAgent back for the next case)" '[ -f "$AG" ]'
OUT=$(env -u SUDO_USER HOME="$T/home" PATH="$T/bin:$PATH" bash "$TOOL/install-610m.sh" --undo 2>&1 <<< YES); RC=$?
check "--undo run from the kept copy: EFI/OC as before the driver, record and LaunchAgent gone" '[ $RC = 0 ] && has "EFI/OC restored" && [ "$(cksum < "$T/esp/EFI/OC/config.plist")" = "$ORIG" ] && [ ! -e "$AG" ] && [ ! -e "$T/home/Radeon610M-backup/last-install" ]'
after; check "after --undo the check has nothing to do and removes its LaunchAgent" '[ $RC = 0 ] && [ -z "$(report | xargs -r grep -l checked 2>/dev/null)" ]'
rm -rf "$TOOL"; : > "$TOOL"   # the folder for the kept copy cannot be made
run --apply; check "the copy of the installer cannot be kept: the installation still finishes, warns and gives the way back from this folder" '[ $RC = 0 ] && has "could not keep a copy of the installer" && has "bash $T/pkg/installer/install-610m.sh --undo" && has "Done. The driver is in the EFI" && [ ! -e "$AG" ]'
rm -f "$TOOL"; run --undo; check "(EFI back for the next case)" '[ $RC = 0 ] && [ "$(cksum < "$T/esp/EFI/OC/config.plist")" = "$ORIG" ]'

echo "== run as root"
registry 02100000 06150000 c1000000
echo 0 > "$T/uid"; mkdir -p "$T/userhome"
run --apply
check "the backups, the record and the LaunchAgent go to the home folder of the person at the Mac" '[ $RC = 0 ] && has "running as root: the backups and the check after the restart go to the home folder of tester ($T/userhome)" && [ -f "$T/userhome/Radeon610M-backup/last-install" ] && [ -f "$T/userhome/Library/LaunchAgents/io.github.rluf.radeon610m.check.plist" ]'
check "and are handed to that person" 'grep -q "^-R tester $T/userhome/Radeon610M-backup$" "$T/chowned" && grep -q "^-R tester $T/userhome/Library/LaunchAgents/io.github.rluf.radeon610m.check.plist$" "$T/chowned"'
echo root > "$T/console-user"; run
check "nobody logged in at the Mac: says so and keeps to its own home folder" '[ $RC = 0 ] && has "running as root and the person logged in at this Mac could not be told"'
echo 501 > "$T/uid"; echo tester > "$T/console-user"

echo "== macOS Tahoe 26, and --update"
echo 26.9 > "$T/version"; echo 25Z999 > "$T/build"
cp "$T/hooks.py" "$T/pkg/installer/check-binaries.py"
echo 1 > "$T/hooks-rc"; run
check "build not on record: check-binaries.py runs by itself and its failure refuses" '[ $RC = 3 ] && has "hooks stand-in" && has "would not come up on this build"'
echo 0 > "$T/hooks-rc"; run
check "it passes: goes on" '[ $RC = 0 ] && has "every point the driver hooks exists on this build"'
run --undo; NOW=$(state); run --update
check "--update with no driver in the EFI: stops, EFI as it was" '[ $RC = 1 ] && has "Use --apply for a first installation" && [ "$(state)" = "$NOW" ]'
rm -f "$T/gva" "$T/defaults"; run --apply
check "--apply sets the AppleGVA preference once" '[ $RC = 0 ] && [ "$(cat "$T/defaults")" = "write /Library/Preferences/com.apple.AppleGVA gvaForceAMDKE -bool YES" ]'
CFG=$(cksum < "$T/esp/EFI/OC/config.plist"); INST=$T/esp/EFI/OC/Kexts/RembrandtGfx.kext/Contents/MacOS/RembrandtGfx
run --update; check "--update with the same kext: nothing to do" '[ $RC = 0 ] && has "the same kext is already installed"'
mkdir -p "$T/new/RembrandtGfx.kext/Contents/MacOS"; echo "kext patch 0071 (Radeon 610M port by Roger Luft)" > "$T/new/RembrandtGfx.kext/Contents/MacOS/RembrandtGfx"
ANSWER=no run --update --kext "$T/new/RembrandtGfx.kext"
check "--update, anything but YES: cancelled, old kext still there" '[ $RC = 1 ] && has "cancelled" && cmp -s "$INST" "$T/pkg/RembrandtGfx.kext/Contents/MacOS/RembrandtGfx"'
run --update --kext "$T/new/RembrandtGfx.kext"
check "--update replaces only the kext, not config.plist or the preference" '[ $RC = 0 ] && has "new:       kext patch 0071 (Radeon 610M port by Roger Luft)" && cmp -s "$INST" "$T/new/RembrandtGfx.kext/Contents/MacOS/RembrandtGfx" && [ "$(cksum < "$T/esp/EFI/OC/config.plist")" = "$CFG" ] && [ "$(wc -l < "$T/defaults")" -eq 1 ]'
BACK=$(printf '%s\n' "$OUT" | sed -n 's/^ *bash .* --update --kext //p' | tail -1)
run --update --kext "$BACK"
check "the way back it prints puts the kext from before back" '[ $RC = 0 ] && [ -n "$BACK" ] && cmp -s "$INST" "$T/pkg/RembrandtGfx.kext/Contents/MacOS/RembrandtGfx"'
run --power; check "--power on Tahoe or another processor: stops, nothing written" '[ $RC = 1 ] && has "--power"'

echo; echo "$PASS passed, $FAIL failed"; [ $FAIL -eq 0 ]
