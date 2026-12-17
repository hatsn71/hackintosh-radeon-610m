# Careful linear decode from an address, with MOVI.N fix, call targets and L32R literals.
import capstone, sys, struct, re
c = open(sys.argv[1], 'rb').read(); B = 0x60000000
md = capstone.Cs(capstone.CS_ARCH_XTENSA, 0)
a = int(sys.argv[2], 16); end = int(sys.argv[3], 16)
while a < end:
    g = list(md.disasm(c[a - B:a - B + 4], a, 1))
    if not g:
        print('%08x ?? %s' % (a, c[a - B:a - B + 3].hex())); a += 1; continue
    g = g[0]; m, o, s = g.mnemonic, g.op_str, g.size
    if s == 2 and (c[a - B] & 0xf) == 0xc and not (c[a - B] & 0x80):
        b0, b1 = c[a - B], c[a - B + 1]; imm = ((b0 >> 4) & 7) << 4 | (b1 >> 4)
        if imm >= 96: imm -= 128
        m, o = 'movi.n', 'a%d, %s' % (b1 & 0xf, hex(imm))
    x = ''
    mm = re.match(r'\. ([+-]0x[0-9a-f]+)', o)
    if m.startswith('call') and mm: x = '  -> %08x' % ((a & ~3) + int(mm.group(1), 16))
    elif mm and (m == 'j' or m.startswith('b') or m.startswith('loop')): x = '  -> %08x' % (a + int(mm.group(1), 16))
    mm = re.match(r'(a\d+), \. (0x[0-9a-f]+)', o)
    if m == 'l32r' and mm:
        la = int(mm.group(2), 16)
        if B <= la < B + len(c) - 4: x = '  ; [%08x]=%08x' % (la, struct.unpack_from('<I', c, la - B)[0])
    print('%08x %-8s %s%s' % (a, m, o, x)); a += s
