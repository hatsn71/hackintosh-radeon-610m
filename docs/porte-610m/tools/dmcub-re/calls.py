import pickle, sys, collections, re
insns = pickle.load(open(sys.argv[1], 'rb'))
byaddr = {a: (s, m, o) for a, s, m, o in insns}
tgt = collections.Counter()
argc = collections.defaultdict(collections.Counter)
for k, (a, s, m, o) in enumerate(insns):
    if m == 'call8':
        t = int(o, 16) if o.startswith('0x') else None
        if t is None: continue
        tgt[t] += 1
        for j in range(k - 1, max(k - 6, 0), -1):
            pa, ps, pm, po = insns[j]
            mm = re.match(r'a10, (-?(?:0x[0-9a-f]+|\d+))$', po)
            if pm in ('movi', 'movi.n') and mm:
                argc[t][int(mm.group(1), 0)] += 1
                break
            if pm.startswith('call') or pm in ('j', 'retw', 'retw.n', 'ret'):
                break
print('call8 targets', len(tgt))
for t, n in tgt.most_common(25):
    e = byaddr.get(t, (0, '?', ''))[1]
    top = argc[t].most_common(8)
    print('%08x n=%3d first=%-6s a10consts=%s' % (t, n, e, top))
