import sys,os,glob,re,math,collections
B=sys.argv[1]; grp={}
for g in 'abcd':
    for f in glob.glob('../../corpus/%s/*.lua'%g): grp[os.path.basename(f)[:-4]]=g
def cost(n):  # instructions of a slot load/store/check on the hot path
    m=re.match(r't2_l([dm])([ift])_',n)
    if m: return ('load',3 if m[1]=='d' else 1)
    if re.match(r't2_ldn_',n): return ('load',4)
    if n.startswith('tm_getup'): return ('load',7)
    if n.startswith('t2_st') and n[5:6] in 'ift' : return ('store',2)
    if n.startswith('t2_sm'): return ('store',1)
    if n=='t2_movemem': return ('store',4)
    if n.startswith('t2_chk') and n[6:7] in 'ift' and len(n)==7: return ('check',2)
    if n.startswith('t2_forloopm'): return ('load',2)
    return None
RC={'n':1,'t':1}
def analyse(path,ins):
    out=collections.Counter(); regs=[]; loops=[]
    R=None
    for l in open(path):
        p=l.split()
        if p[0]=='R': R=dict(name=p[1]+p[2]+p[3],ri=int(p[5]),rf=int(p[6]),nr=int(p[8]),N={},items=[],ev=[],cnt={}); regs.append(R); c=0; role=0
        elif p[0]=='N': R['N'][int(p[1])]=(int(p[2]),int(p[3]),int(p[4]),[tuple(map(int,x.split(':'))) for x in p[5:]])
        elif p[0]=='C':
            role,node,c=int(p[1]),int(p[2]),int(p[3])
            if role==0 and node not in R['cnt']: R['cnt'][node]=c
        elif p[0]=='I': R['items'].append((p[1],int(p[2]),p[3],int(p[4]),int(p[5]),c))
        elif p[0]=='E': R['ev'].append((int(p[1]),p[2],int(p[3]),int(p[4]),int(p[5])))
    hot=None
    for R in regs:
        N=R['N']; cnt=R['cnt']
        has2={N[n][2] for n in N if N[n][1]}   # loops with steady nodes
        inl=lambda n: n in N and N[n][2]>=0
        body=lambda n: inl(n) and (N[n][1] or N[n][2] not in has2)
        for (nm,ra,why,role,n,c) in R['items']:
            k=cost(nm)
            if k:
                w='loop' if body(n) else 'rest'
                if k[0]=='load': t='known' if re.match(r't2_lm|t2_forloopm',nm) else 'checked'
                elif k[0]=='store': t='spill' if why=='p' else 'flush'
                else: t='check'
                out[w,k[0],t]+=k[1]*c
            elif re.match(r't2_[fi]mov_\d_\d',nm): out['move',why]+=c
            elif nm.startswith('t2_fcvt'): out['conv',]+=2*c
        for (n,k,s,ty,r) in R['ev']:
            if k=='g': out['generic field',]+=11*cnt.get(n,0)
            if k=='T' : out['array by slot',]+=3*cnt.get(n,0)
        # innermost loops: recolour
        by=collections.defaultdict(list)
        for n in N:
            if body(n): by[N[n][2]].append(n)
        for h,ns in by.items():
            S=set(ns); act=max((cnt.get(n,0) for n in ns),default=0)
            if act==0: continue
            ent=max((cnt.get(n,0) for n in N if N[n][2]==h and not N[n][1]),default=0) if h in has2 else 0
            pen=collections.Counter(); cls={}; used=set(); cur=0
            for (n,k,s,ty,r) in R['ev']:
                if n not in S or s>=250: continue
                c=cnt.get(n,0)
                if ty==0: ty=1
                if k in 'rlm': pen[s]+=1*c
                elif k=='w': pen[s]+=2*c
                elif k in 'tT': pen[s]+=3*c
                elif k=='g': pen[s]+=11*c
                cls[s]=2 if ty==2 else 1; used.add(s)
            for (nm,ra,why,role,n,c) in R['items']:
                k=cost(nm)
                if n in S and k and ((k[0]=='load' and re.match(r't2_lm|t2_forloopm',nm)) or (k[0]=='store' and why=='p') or nm.startswith('tm_getup')): cur+=k[1]*c
            for (n,k,s,ty,r) in R['ev']:
                if n in S and k=='g': cur+=11*cnt.get(n,0)
                if n in S and k=='T': cur+=3*cnt.get(n,0)
            live={n:[(s,2 if t==2 else 1) for s,t,c in N[n][3]] for n in ns}
            # pressure: live at once, of all and of those used in the loop
            pr={}
            for q in (1,2):
                pr[q]=max((sum(1 for s,t in live[n] if t==q) for n in ns),default=0)
                pr[q+2]=max((len({s for s,t in live[n] if t==q and s in used}|{s for (m,k,s,ty,r) in R['ev'] if m==n and cls.get(s)==q}) for n in ns),default=0)
            res={}
            lv={n:{s for s,t in live[n]} for n in ns}
            evn=collections.defaultdict(set)
            for (n,k,s,ty,r) in R['ev']:
                if n in S: evn[n].add(s)
            for add in (0,1,2,3):
                left=0; border=0
                for q in (1,2):
                    K=(R['ri'] if q==1 else R['rf'])+(add if q==1 else 0)
                    K0=(5 if q==1 else 7)+(add if q==1 else 0); K=K if add==0 else K0-((5-R['ri']) if q==1 else 0)
                    col={}
                    for s in sorted((s for s in used if cls[s]==q),key=lambda s:-pen[s]):
                        occ=set()
                        for n in ns:
                            if s in lv[n] or s in evn[n]:
                                occ|={col[z] for z in (lv[n]|evn[n]) if z in col and z!=s}
                        fr=[c for c in range(K) if c not in occ]
                        if fr: col[s]=fr[0]; border+=3*ent
                        else: left+=pen[s]
                res[add]=left+border
            # B: at each place the best K of those live there, and one more access at each change
            left=0
            for q in (1,2):
                K=R['ri'] if q==1 else R['rf']
                order=sorted(ns,key=lambda n:N[n][0]); inr=set(); seq=[(n,s) for n in order for s in evn[n] if cls.get(s)==q]
                L=len(seq)
                for pas in (0,1):
                    for i,(n,s) in enumerate(seq):
                        if s in inr: continue
                        if pas==1: left+=(1)*cnt.get(n,0)+(1)*cnt.get(n,0)*(0.5)
                        if len(inr)>=K:
                            def nxt(z):
                                for j in range(1,L+1):
                                    if seq[(i+j)%L][1]==z: return j
                                return L+1
                            inr.discard(max(inr,key=nxt))
                        inr.add(s)
            res['B']=min(left+3*ent*0.5,res[0])
            out['L','now']+=cur
            for k in res: out['L',k]+=min(res[k],cur)
            iw=cur
            tot=act*len(ns)
            loops.append((tot,R['name'],h,pr,(R['ri'],R['rf']),cur,res))
    loops.sort(key=lambda x:-x[0])
    return out,loops
rows=[]
for f in glob.glob(B+'/al/*'):
    if f.endswith('.o'): continue
    n=os.path.basename(f); ins=float(open(B+'/bd/'+n+'.ins').read().split()[1])
    o,l=analyse(f,ins); rows.append((grp.get(n) or n[0]+'.',n,{k:v/ins*100 for k,v in o.items()},l,ins))
sets=[('a','a'),('b','b'),('c','c'),('d','d'),('a+c','ac'),('b+d','bd'),('40','abcd'),('b.',['b.']),('u.',['u.'])]
keys=[('loop','load','known'),('loop','load','checked'),('loop','store','spill'),('loop','store','flush'),('loop','check','check'),('rest','load','known'),('rest','load','checked'),('rest','store','spill'),('rest','store','flush'),('rest','check','check'),('move','c'),('move','O'),('move','o'),('move','L'),('move','S'),('move','-'),('conv',),('generic field',),('array by slot',),('L','now'),('L',0),('L','B'),('L',1),('L',2),('L',3)]
nset={'abcd':40,'ac':20,'bd':20,'a':10,'b':10,'c':10,'d':10}
print('%-26s'%'% of instructions',' '.join('%6s'%t for t,_ in sets))
for k in keys:
    print('%-26s'%' '.join(map(str,k)),' '.join('%6.2f'%(sum(r[2].get(k,0) for r in rows if r[0] in g)/(nset.get(g) if isinstance(g,str) else (32 if g==['b.'] else 8))) for t,g in sets))
import pickle; pickle.dump([(r[0],r[1],r[2],[x[:7] for x in r[3][:3]],r[4]) for r in rows],open(B+'/al.pkl','wb'))

# hottest loop of each program
print()
fit=collections.Counter(); W=collections.Counter()
for r in rows:
    if not r[3]: continue
    T=sum(l[0] for l in r[3])
    for l in r[3]:
        pr,(ri,rf)=l[3],l[4]; w=l[0]/T; g='40' if r[0] in 'abcd' else r[0]
        c=('all live fit' if pr[1]<=ri and pr[2]<=rf else 'used in loop fit' if pr[3]<=ri and pr[4]<=rf else 'too few')
        W[g,c]+=w; W[g,'int' if pr[3]>ri else 'x']+=w; W[g,'flt' if pr[4]>rf else 'y']+=w; W[g,'n']+=w
    l=r[3][0]; g='40' if r[0] in 'abcd' else r[0]
    fit[g,('all live fit' if l[3][1]<=l[4][0] and l[3][2]<=l[4][1] else 'used in loop fit' if l[3][3]<=l[4][0] and l[3][4]<=l[4][1] else 'too few')]+=1
for g in ('40','b.','u.'): print(g,'share of loop turns:',{k[1]:round(100*v/W[g,'n']) for k,v in W.items() if k[0]==g and k[1] not in 'nxy'},'hottest loop, programs:',{k[1]:v for k,v in fit.items() if k[0]==g})
for r in sorted(rows,key=lambda r:-(r[2].get(('L','now'),0)-r[2].get(('L',0),0)))[:16]: print(r[1],'now %.1f A %.1f B %.1f +1 %.1f +3 %.1f'%tuple(r[2].get(('L',k),0) for k in ('now',0,'B',1,3)),'hot loop ints live/used %d/%d of %d, floats %d/%d of %d'%(r[3][0][3][1],r[3][0][3][3],r[3][0][4][0],r[3][0][3][2],r[3][0][3][4],r[3][0][4][1]))
print()
for g,t in ((('a','b','c','d'),'40'),(('b.',),'b.'),(('u.',),'u.')):
    n=0;s=0;q=0;f=0
    for r in rows:
        if r[0] in g and r[3]:
            T=sum(l[0] for l in r[3]); n+=1; s+=sum(l[0] for l in r[3] if l[4][0]==4)/T; f+=sum(l[0] for l in r[3] if l[4][1]==6)/T
            q+=sum(l[0] for l in r[3] if l[4][0]==4 and l[3][3]==5)/T
    print(t,'loop turns with the integer scratch reserved %.0f%%, float scratch %.0f%%; needing just that one %.0f%%'%(100*s/n,100*f/n,100*q/n))
