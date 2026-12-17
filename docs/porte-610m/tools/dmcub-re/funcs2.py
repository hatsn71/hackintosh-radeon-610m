import capstone, sys, re, pickle
code = open(sys.argv[1], 'rb').read(); B = 0x60000000; END = B + len(code)
md = capstone.Cs(capstone.CS_ARCH_XTENSA, 0)
cand = [B + o for o in range(0, len(code) - 3, 4) if code[o] == 0x36 and (code[o + 1] & 0x0f) == 1]
body = {}
for k, f in enumerate(cand):
    lim = cand[k + 1] if k + 1 < len(cand) else END
    out = []
    for i in md.disasm(code[f - B:lim - B], f):
        out.append((i.address, i.size, i.mnemonic, i.op_str))
    if out and out[0][2] == 'entry':
        body[f] = out
pickle.dump(body, open(sys.argv[2], 'wb'))
print('candidates', len(cand), 'functions', len(body), 'insns', sum(len(v) for v in body.values()))
