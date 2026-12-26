#!/usr/bin/env python3
"""Read-only register capture from a list file, through amdgpu debugfs (amdgpu loaded).

  sudo python3 reg_capture.py LIST LABEL

LIST: lines "0xADDR NAME" (absolute dword addresses, '#' comments), e.g. mmhub230_regs_full.txt.
Writes dmcub-capture/LABEL/regs_<list name>.txt next to this script: "addr name value" per line.
"""
import glob, os, struct, sys, time

def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    lst, label = sys.argv[1], sys.argv[2]
    cands = glob.glob("/sys/kernel/debug/dri/*/amdgpu_regs")
    if not cands:
        sys.exit("no amdgpu debugfs (is amdgpu loaded? is debugfs mounted?)")
    f = os.open(cands[0], os.O_RDONLY)
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "dmcub-capture", label)
    os.makedirs(out, exist_ok=True)
    rows, cache = [], {}
    for l in open(lst):
        if not l.strip() or l.startswith("#"):
            continue
        a, n = l.split()[:2]
        a = int(a, 16)
        if a not in cache:
            try:
                cache[a] = struct.unpack("<I", os.pread(f, 4, a * 4))[0]
            except OSError:
                cache[a] = None
        v = cache[a]
        rows.append("%05x %-56s %s\n" % (a, n, "--------" if v is None else "%08x" % v))
    name = os.path.splitext(os.path.basename(lst))[0]
    path = os.path.join(out, "regs_%s.txt" % name)
    open(path, "w").write("# %s, %s, %d registers\n" % (name, time.ctime(), len(rows)) + "".join(rows))
    print("wrote", path)

main()
