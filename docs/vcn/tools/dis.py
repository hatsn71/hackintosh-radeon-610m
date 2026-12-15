# usage: dis.py BUNDLE SYMBOL|0xADDR [LEN]  -> annotated disassembly from SystemKernelExtensions.kc
import importlib.util, sys, subprocess, re, os, bisect, struct
spec = importlib.util.spec_from_file_location("cb", os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../../installer/check-binaries.py"))
cb = importlib.util.module_from_spec(spec); spec.loader.exec_module(cb)
import tempfile; S = tempfile.mkdtemp(prefix="vcn-dis-")
kc = cb.KC(cb.KC_SYS)
bid = sys.argv[1]
if not bid.startswith("com."): bid = "com.apple.kext." + bid
syms = kc.symbols(bid)
byaddr = sorted((v, n) for n, v in syms.items())
addrs = [a for a, _ in byaddr]
start = int(sys.argv[2], 16) if sys.argv[2].startswith("0x") else syms[sys.argv[2]]
if len(sys.argv) > 3: length = int(sys.argv[3], 0)
else:
    i = bisect.bisect_right(addrs, start)
    length = min((addrs[i] - start) if i < len(addrs) else 0x400, 0x3000)
data = kc.bytes_at(start, length)
asm = os.path.join(S, "_d.s"); obj = os.path.join(S, "_d.o")
with open(asm, "w") as f:
    f.write(".text\n")
    for k in range(0, len(data), 16):
        f.write(".byte " + ",".join(str(b) for b in data[k:k+16]) + "\n")
subprocess.run(["clang", "-c", "-arch", "x86_64", asm, "-o", obj], check=True)
out = subprocess.run(["/Library/Developer/CommandLineTools/usr/bin/llvm-objdump", "-d", "--no-show-raw-insn",
                      "--x86-asm-syntax=intel", obj], capture_output=True, text=True).stdout
def name(a):
    i = bisect.bisect_right(addrs, a) - 1
    if i >= 0 and a - addrs[i] < 0x4000:
        return byaddr[i][1] + ("+%#x" % (a - addrs[i]) if a != addrs[i] else "")
    b = kc.bytes_at(a, 64)
    if b and b[:1].isascii() and 0 < b.find(b"\0") and all(32 <= c < 127 for c in b[:b.find(b"\0")]):
        return '"' + b[:b.find(b"\0")].decode() + '"'
    return None
print("##", bid, name(start), hex(start), hex(length))
for line in out.splitlines():
    m = re.match(r"\s*([0-9a-f]+):\s+(.*)", line)
    if not m: continue
    a, ins = int(m.group(1), 16) + start, m.group(2)
    ins = re.sub(r"0x([0-9a-f]+) <__text\+0x[0-9a-f]+>", lambda q: "%#x" % ((int(q.group(1),16)+start) & 0xffffffff), ins)
    ins = re.sub(r"## 0x([0-9a-f]+)", lambda q: "# %#x" % ((int(q.group(1),16)+start) & 0xffffffff), ins)
    note = ""
    t = re.search(r"^(?:call|jmp|j\w+)\s+0x([0-9a-f]+)", ins)
    r = re.search(r"\[rip ([+-]) 0x([0-9a-f]+)\]", ins)
    if t: n = name(int(t.group(1), 16)); note = n or ""
    elif r:
        # rip-relative: next instruction address unknown here; approximate with objdump's comment
        c = re.search(r"# 0x([0-9a-f]+)", ins)
        if c: n = name(int(c.group(1), 16)); note = n or ""
    print("%x: %s%s" % (a, ins, ("    ; " + note) if note else ""))
