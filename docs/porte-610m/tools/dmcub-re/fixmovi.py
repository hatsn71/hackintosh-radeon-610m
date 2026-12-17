# Capstone 6 decodes some MOVI.N (op0 0xC, bit 7 clear) wrongly (e.g. as break.n): re-decode every 2-byte insn.
import pickle, sys
body = pickle.load(open(sys.argv[1], 'rb')); code = open(sys.argv[2], 'rb').read(); B = 0x60000000
fixed = 0
for f, ins in body.items():
    for k, (a, s, m, o) in enumerate(ins):
        if s != 2: continue
        b0, b1 = code[a - B], code[a - B + 1]
        if (b0 & 0xf) == 0xc and not (b0 & 0x80):
            imm = ((b0 >> 4) & 7) << 4 | (b1 >> 4)
            if imm >= 96: imm -= 128
            new = ('movi.n', 'a%d, %s' % (b1 & 0xf, hex(imm) if imm >= 0 else str(imm)))
            if (m, o) != new:
                ins[k] = (a, s, new[0], new[1]); fixed += 1
pickle.dump(body, open(sys.argv[3], 'wb'))
print('fixed', fixed)
