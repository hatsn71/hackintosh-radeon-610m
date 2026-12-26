# Function bodies with Capstone + fixes: MOVI.N re-decode, Xtensa cache instructions (op0=2, r=7) as 3-byte ops.
import capstone, sys, pickle
code = open(sys.argv[1], 'rb').read(); B = 0x60000000; END = B + len(code)
md = capstone.Cs(capstone.CS_ARCH_XTENSA, 0)
CACHE = {0: 'dpfr', 1: 'dpfw', 2: 'dpfro', 3: 'dpfwo', 4: 'dhwb', 5: 'dhwbi', 6: 'dhi', 7: 'dii', 8: 'dcache8', 12: 'ipf', 13: 'icache13', 14: 'ihi', 15: 'iii'}
def dec(a):
    b0, b1 = code[a - B], code[a - B + 1]
    if (b0 & 0xf) == 2 and (b1 >> 4) == 7:
        return (a, 3, CACHE.get(b0 >> 4, 'cache%d' % (b0 >> 4)), 'a%d, %d' % (b1 & 0xf, code[a - B + 2] * 4))
    g = list(md.disasm(code[a - B:a - B + 4], a, 1))
    if not g: return None
    g = g[0]; m, o = g.mnemonic, g.op_str
    if g.size == 2 and (b0 & 0xf) == 0xc and not (b0 & 0x80):
        imm = ((b0 >> 4) & 7) << 4 | (b1 >> 4)
        if imm >= 96: imm -= 128
        m, o = 'movi.n', 'a%d, %s' % (b1 & 0xf, hex(imm))
    return (a, g.size, m, o)
cand = [B + o for o in range(0, len(code) - 3, 4) if code[o] == 0x36 and (code[o + 1] & 0x0f) == 1]
body = {}
for k, f in enumerate(cand):
    lim = cand[k + 1] if k + 1 < len(cand) else END
    a = f; out = []
    while a < lim:
        d = dec(a)
        if d is None: out.append((a, 1, '??', code[a - B:a - B + 3].hex())); a += 1; continue
        out.append(d); a += d[1]
    body[f] = out
pickle.dump(body, open(sys.argv[2], 'wb'))
import collections
print('functions', len(body), 'insns', sum(len(v) for v in body.values()), collections.Counter(m for v in body.values() for a,s,m,o in v if m in CACHE.values() or m=='??'))
