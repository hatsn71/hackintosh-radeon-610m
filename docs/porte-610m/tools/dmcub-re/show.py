import pickle, sys, re, struct
body = pickle.load(open(sys.argv[1], 'rb')); code = open(sys.argv[2], 'rb').read(); B = 0x60000000
def tgt(a, o):
    mm = re.match(r'\. ([+-]0x[0-9a-f]+)', o)
    return (a & ~3) + int(mm.group(1), 16) if mm else None
def lit(a, o):
    # l32r aX, . -0xNN : literal at ((a+3) & ~3) + off  (Xtensa: (PC+3)&~3 + (imm16-1..)<<2; capstone gives offset)
    mm = re.match(r'(a\d+), \. (0x[0-9a-f]+)', o)
    if not mm: return ''
    la = int(mm.group(2), 16)
    if B <= la < B + len(code) - 4:
        return '  ; [%08x]=%08x' % (la, struct.unpack_from('<I', code, la - B)[0])
    return ''
for f in [int(x, 16) for x in sys.argv[3:]]:
    print('==== fn %08x' % f)
    for a, s, m, o in body[f]:
        extra = ''
        if m.startswith('call') or m in ('j',) or m.startswith('b'):
            t = tgt(a, o)
            if t: extra = '  -> %08x' % t
        if m == 'l32r': extra = lit(a, o)
        print('%08x  %-8s %s%s' % (a, m, o, extra))
