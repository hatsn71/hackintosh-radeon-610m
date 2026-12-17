import pickle,sys,re,collections
body=pickle.load(open(sys.argv[1],'rb'))
def tgt(a,o):
    mm=re.match(r'\. ([+-]0x[0-9a-f]+)',o); return (a&~3)+int(mm.group(1),16) if mm else None
def val(ins,k,reg):
    for j in range(k-1,-1,-1):
        pa,ps,pm,po=ins[j]
        if re.match(reg+r'\b',po) and not pm.startswith(('s32','s16','s8','b','call','l32r')):
            if pm in ('movi','movi.n'): return int(po.split(', ')[1],0)
            return '%s %s'%(pm,po)
        if pm=='l32r' and po.startswith(reg+','): return 'l32r'
    return None
sites=collections.defaultdict(list)
for f,ins in body.items():
    for k,(a,s,m,o) in enumerate(ins):
        if m=='call8' and tgt(a,o)==0x60008d0c:
            sites[val(ins,k,'a11')].append((f,a,val(ins,k,'a10'),val(ins,k,'a12'),val(ins,k,'a13')))
want=[int(x,0) for x in sys.argv[2:]]
for w in want:
    print('code',w,hex(w) if isinstance(w,int) else w)
    for f,a,cat,p0,p1 in sites.get(w,[]): print('   fn %08x call %08x cat %s p0 %s p1 %s'%(f,a,cat,p0,p1))
print('non-const codes:',[(k,len(v)) for k,v in sites.items() if not isinstance(k,int)])
