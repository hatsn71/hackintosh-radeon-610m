import capstone, sys, collections, pickle
code = open(sys.argv[1], 'rb').read()
BASE = 0x60000000
md = capstone.Cs(capstone.CS_ARCH_XTENSA, 0)
md.skipdata = True
insns = []
for i in md.disasm(code, BASE):
    insns.append((i.address, i.size, i.mnemonic, i.op_str))
pickle.dump(insns, open(sys.argv[2], 'wb'))
c = collections.Counter(m for a, s, m, o in insns)
print(len(insns), 'insns'); print(c.most_common(40))
