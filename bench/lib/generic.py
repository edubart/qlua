import sys,os,glob,re,collections
B=sys.argv[1]; grp={}
for g in 'abcd':
    for f in glob.glob('../../corpus/%s/*.lua'%g): grp[os.path.basename(f)[:-4]]=g
sym={}; base=0
for l in open(B+'/al2/nm'):
    p=l.split()
    if len(p)==3 and p[1] in 'tT': sym.setdefault(int(p[0],16),p[2])
    if p[-1]=='luaV_execute': base=int(p[0],16)
def cost(n):
    m=re.match(r't2_l([dm])([ift])_',n)
    if m: return ('load',3 if m[1]=='d' else 1)
    if n.startswith('t2_ldn_'): return ('load',4)
    if n.startswith('tm_getup'): return ('upv',7)
    if n.startswith('t2_st') and n[5:6] in 'ift': return ('store',2)
    if n.startswith('t2_sm'): return ('store',1)
    if n=='t2_movemem': return ('store',4)
    if re.match(r't2_chk[ift]$',n): return ('load',2)
PL={0:'bridge',1:'tier1 form'}
def label(p):
    pc,op,plan,lo,hi,cs,cp,inl,*cal=p
    c=''
    if cal:
        c=cal[0]
        if c.startswith('C:'): c='C '+re.sub(r'\..*','',sym.get(int(c[2:],16) + base & 0xffffffffffffffff if int(c[2:],16)<1<<63 else int(c[2:],16)-(1<<64)+base,'?'))
    if inl: return op+' inlined'
    return (op+' '+c).strip()
def run(path,ins):
    out=collections.Counter(); regs=[]
    for l in open(path):
        p=l.split()
        if p[0]=='R': R=dict(N={},items=[],P={}); regs.append(R); c=0
        elif p[0]=='N': R['N'][int(p[1])]=(int(p[2]),int(p[3]),int(p[4]))
        elif p[0]=='C': c=int(p[3])
        elif p[0]=='I': R['items'].append((p[1],int(p[2]),p[3],int(p[4]),int(p[5]),int(p[6]),c))
        elif p[0]=='P': R['P'][int(p[1])]=[int(p[1]),p[2]]+[int(x) for x in p[3:9]]+[' '.join(p[9:])]*(len(p)>9)
    for R in regs:
        P=R['P']; order=sorted(P)
        def before(pc,s):
            q=pc-1; start=P[pc][5] if pc in P else -1; k=0
            while k<4000:
                k+=1
                if q<0: return None
                if start>=0 and q<start:
                    if pc not in P: return None
                    cp=P[pc][6]
                    if cp not in P: return None
                    pc=cp; q=cp-1; start=P[cp][5]; continue
                if q in P and not P[q][1].startswith('MMBIN') and P[q][1]!='EXTRAARG':
                    x=P[q]
                    if x[5]==start:
                        if x[7]: # inlined call: its code writes the slots
                            if s>=x[3]: return x
                        elif x[2]==0 or x[3]<=s<x[4]: return x
                elif q not in P and q<order[0]: return None
                q-=1
            return None
        for (nm,ra,why,role,n,pc,c) in R['items']:
            k=cost(nm)
            if not k or role==2: continue
            v=k[1]*c/ins*100
            if k[0]=='upv': out['upvalue: load with check']+=v; continue
            if k[0]=='store':
                if why=='p': out['(no register)']+=v
                elif why in 'ek': out['edge store: '+{'e':'copy or other','k':'(no register)'}[why]]+=v
                elif why in 'gvtu': out['edge store: '+{'g':'number or table later, state in memory','v':'variable, no typed use later','t':'temporary, dead or for generic code','u':'slot of a caller'}[why]]+=v
                else: out[(label(P[pc]) if pc in P else '?')+'|s']+=v
            else:
                if nm.startswith('t2_lm'): out['(no register)']+=v; continue
                x=before(R['N'][n][1] if why=='e' and n in R['N'] else pc,ra)
                out[('entry or before the loop' if x is None else label(x))+'|l']+=v
    return out
rows=[]
for f in glob.glob(B+'/al2/*.log'):
    n=os.path.basename(f)[:-4]; ins=float(open(B+'/bd/'+n+'.ins').read().split()[1]); rows.append((grp.get(n) or n[:2],n,run(f,ins)))
S=[('a+c','ac',20),('b+d','bd',20),('40','abcd',40),('b.',['b.'],32),('u.',['u.'],8)]
tot=collections.Counter(); 
for r in rows:
    for k,v in r[2].items(): tot[k.split('|')[0]]+=v
print('%-34s'%'% of instructions',' '.join('%5s'%s[0] for s in S),' store  load  programs over 0.3%')
for k,_ in tot.most_common(34):
    g=lambda r:r[2].get(k,0)+r[2].get(k+'|s',0)+r[2].get(k+'|l',0)
    print('%-34s'%k[:34],' '.join('%5.2f'%(sum(g(r) for r in rows if r[0] in s[1])/s[2]) for s in S),' %5.2f %5.2f'%(sum(r[2].get(k+'|s',0) for r in rows if r[0] in 'abcd')/40,sum(r[2].get(k+'|l',0) for r in rows if r[0] in 'abcd')/40),'%3d'%sum(g(r)>0.3 for r in rows),' '.join('%s %.0f'%(r[1],g(r)) for r in sorted(rows,key=lambda r:-g(r))[:4] if g(r)>=1))
