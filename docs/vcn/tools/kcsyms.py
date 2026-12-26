import os
import importlib.util, sys, re
spec = importlib.util.spec_from_file_location("cb", os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../../installer/check-binaries.py"))
cb = importlib.util.module_from_spec(spec); spec.loader.exec_module(cb)
pat = re.compile(sys.argv[1], re.I)
for path in (cb.KC_BOOT, cb.KC_SYS):
    try: kc = cb.KC(path)
    except Exception as e: print("skip", path, e); continue
    for bid in sorted(kc.entries):
        if "AMD" not in bid: continue
        syms = kc.symbols(bid)
        hits = sorted((v, n) for n, v in syms.items() if pat.search(n))
        print("##", path.split('/')[-1], bid, len(syms), "syms,", len(hits), "hits")
        for v, n in hits[: int(sys.argv[2]) if len(sys.argv) > 2 else 400]:
            print("  %x %s" % (v, n))
