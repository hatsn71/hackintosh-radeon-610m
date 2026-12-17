import pickle, sys, re, collections
body = pickle.load(open(sys.argv[1], 'rb'))
def tgt(a, o):
    mm = re.match(r'\. ([+-]0x[0-9a-f]+)', o)
    return (a & ~3) + int(mm.group(1), 16) if mm else None
calls = collections.Counter(); a10 = collections.defaultdict(collections.Counter)
for f, ins in body.items():
    for k, (a, s, m, o) in enumerate(ins):
        if m != 'call8': continue
        t = tgt(a, o); calls[t] += 1
        for j in range(k - 1, max(k - 8, -1), -1):
            pa, ps, pm, po = ins[j]
            mm = re.match(r'a10, (-?(?:0x[0-9a-f]+|\d+))$', po)
            if pm in ('movi', 'movi.n') and mm: a10[t][int(mm.group(1), 0)] += 1; break
            if pm.startswith('call') or pm in ('j',): break
for t, n in calls.most_common(20):
    print('%08x calls=%3d a10=%s' % (t, n, sorted(a10[t].items())[:30]))
