import pickle, sys, re, collections
body = pickle.load(open(sys.argv[1], 'rb'))
vals = [int(x, 0) for x in sys.argv[2:]]
def tgt(a, o):
    mm = re.match(r'\. ([+-]0x[0-9a-f]+)', o)
    return (a & ~3) + int(mm.group(1), 16) if mm else None
res = collections.defaultdict(list)
for f, ins in body.items():
    for k, (a, s, m, o) in enumerate(ins):
        mm = re.match(r'(a\d+), (-?(?:0x[0-9a-f]+|\d+))$', o)
        if m in ('movi', 'movi.n') and mm and int(mm.group(2), 0) in vals:
            # next call within 6 insns
            nxt = None
            for j in range(k + 1, min(k + 8, len(ins))):
                if ins[j][2].startswith('call'): nxt = (ins[j][0], tgt(ins[j][0], ins[j][3])); break
            res[int(mm.group(2), 0)].append((f, a, mm.group(1), nxt))
for v in vals:
    print('== value', v, hex(v), len(res[v]))
    for f, a, reg, nxt in res[v][:15]:
        print('  fn %08x at %08x %s -> %s' % (f, a, reg, ('call@%08x -> %08x' % nxt) if nxt else '-'))
