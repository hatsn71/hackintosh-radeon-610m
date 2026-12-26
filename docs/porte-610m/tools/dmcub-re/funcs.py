import capstone, sys, re, collections, pickle
code = open(sys.argv[1], 'rb').read(); B = 0x60000000; END = B + len(code)
md = capstone.Cs(capstone.CS_ARCH_XTENSA, 0)
def tgt(a, o):
    mm = re.match(r'\. ([+-]0x[0-9a-f]+)', o)
    return (a & ~3) + int(mm.group(1), 16) if mm else None
funcs = set()
# seed: all call8 targets from a linear sweep
md.skipdata = True
for i in md.disasm(code, B):
    if i.mnemonic in ('call8', 'call4', 'call12', 'call0'):
        t = tgt(i.address, i.op_str)
        if t and B <= t < END and code[t - B] == 0x36: funcs.add(t)
md.skipdata = False
body = {}
changed = True
while changed:
    changed = False
    fl = sorted(funcs)
    for k, f in enumerate(fl):
        if f in body: continue
        lim = fl[k + 1] if k + 1 < len(fl) else END
        out = []
        for i in md.disasm(code[f - B:lim - B], f):
            out.append((i.address, i.size, i.mnemonic, i.op_str))
            if i.mnemonic in ('call8', 'call4', 'call12'):
                t = tgt(i.address, i.op_str)
                if t and B <= t < END and code[t - B] == 0x36 and t not in funcs:
                    funcs.add(t); changed = True
        body[f] = out
pickle.dump(body, open(sys.argv[2], 'wb'))
print('functions', len(body), 'insns', sum(len(v) for v in body.values()))
