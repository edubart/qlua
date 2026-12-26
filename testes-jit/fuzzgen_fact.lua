-- testes-jit/fuzzgen_fact.lua SEED: what a region knows about methods and
-- '__index' functions, and the stores between two calls that end it.
-- dense: a few simple pure '__index' functions, short methods, the same names on the same
-- objects several times per iteration, and between them stores in line (no bridge)
local seed=tonumber(arg[1]) or 1 math.randomseed(seed*3571+5)
local R=math.random local function P(t) return t[R(#t)] end local function C(p) return R(100)<=p end
local o={} local function w(f,...) o[#o+1]=f:format(...) end
w"local A,B,D={},{},{} local cur,oth,sw,u1,u2=A,B,true"
local bodies={"s.x+a","a*2","s.x*%d+a","s.y-a","s.x+s.y","a+%d","s.x"}
local writes={"","","","","s.x=s.x+1 ","s.y=a ","s.z=a "}
for i,c in ipairs{"A","B","D"} do for m=1,3 do w("function %s.m%d(s,a) %sreturn %s end",c,m,P(writes),(P(bodies):gsub("%%d",tostring(i*10+m)))) end
 w("function %s.set(s,v) s.cls=v return 1 end function %s.up(s,v) cur=v return 2 end function %s.me(s) return s end",c,c,c) end
local shapes={{"return cur[k]","u"},{"return t.cls[k]","f"},{"local c=t.cls return c[k]","f"},{"if sw then return A[k] end return B[k]","s"},{"if t.fl then return A[k] end return B[k]","l"},{"return A[k]","A"},{"if t.fl then return cur[k] end return oth[k]","ul"},{"return t.nx.cls[k]","n"},{"local v=cur[k] if v then return v end return D[k]","u"},{"return t.p.q.cls[k]","p"}}
local s1,s2=P(shapes),P(shapes) if C(50) then s2=s1 end
local tabcls=C(15)
w("local mt1={__index=%s} local mt2={__index=%s}",tabcls and "A" or ("function(t,k) %s end"):format(s1[1]),C(15) and "B" or ("function(t,k) %s end"):format(s2[1]))
w"local O={}"
w[[local function reset() cur,oth,sw=A,B,true for i=1,3 do O[i]={x=i,y=2,z=0,fl=true,cls=A,w=1} end O[1].nx=O[2] O[2].nx=O[3] O[3].nx=O[1]
 for i=1,3 do O[i].p={q=O[i%%3+1]} setmetatable(O[i],i==3 and mt2 or mt1) end u1,u2=O[1],O[2] end reset()]]
local obs=C(70) and {"a","a","b"} or {"a","b","u1","u2","a","a.nx","a:me()"}
local kinds=(s1[2]..s2[2])
local evs={}
local function add(...) for _,e in ipairs{...} do evs[#evs+1]=e end end
if kinds:find"u" then add("cur=B","cur=A","cur,oth=oth,cur","cur=(cur==A) and B or A") end
if kinds:find"[fnp]" then add("%s.cls=B","%s.cls=A","%s.cls=D","%s.cls=(%s.cls==A) and B or A","%s.nx.cls=B") end
if kinds:find"s" then add("sw=not sw","sw=false","sw=nil","sw=1") end
if kinds:find"l" then add("%s.fl=not %s.fl","%s.fl=false","%s.fl=i","%s.fl=2.5") end
if kinds:find"n" then add("%s.nx=%s","%s.nx=a") end if kinds:find"p" then add("%s.p.q=%s","%s.p=O[i%%3+1].p") end
add("a,b=b,a","a=b","A.m1=B.m1","A.m1=D.m1","%s.m1=D.m2","%s.m1=nil","%s[kk]=D.m1","A[kk]=D.m2","u1=a","u1,u2=u2,u1","a=a.nx","B.m1,B.m2=B.m2,B.m1","%s.x=i","%s.y=i*0.5","c=a a=b b=c","%s.w=s","mt1.__index=mt2.__index","mt1.__index=A","mt2.__index=B")
local names={"m1","m1","m1","m2"} 
local function ev() return (P(evs):gsub("%%s",(P(obs):gsub("a:me%(%)","a"))):gsub("%%%%","%%")) end
local function call(d) local x=P(obs) if d<2 and C(15) then return ("%s:%s(%s)"):format(x,P(names),call(d+1)) end
 if C(8) then return ("%s:%s(%s:set(%s))"):format(x,P(names),x,P{"A","B"}) end if C(6) then return ("%s:%s(%s:up(%s))"):format(x,P(names),x,P{"A","B"}) end
 return ("%s:%s(%s)"):format(x,P(names),P{"i","1","s","2","i"}) end
local nf=5
for f=1,nf do w("local function f%d(a,b,c,n,e,kk) local s=0 %s",f,P{"for i=1,n do","for i=1,n do","local i=0 while i<n do i=i+1","for q=1,2 do for i=q,n do"})
 local nest=o[#o]:find"q=1" 
 local function cl() w("  s=s+%s%s",call(0),C(40) and "*2+"..call(0) or "") end
 for q=1,R(1,2) do cl() end
 local r=R(10)
 if r<=6 then w("  if i==e then %s end",ev()) elseif r<=8 then w("  if i%%%%%d==%d then %s end",R(2,5),R(0,1),ev()) else w("  %s",ev()) end
 for q=1,R(1,3) do cl() end
 if C(25) then w("  if %s then s=s-%s else s=s+1 end",P{"s>100","i%%2==0","a==b"},call(1)) end
 if C(25) then w("  if i==e+1 then %s end",ev()) cl() end
 w("  s=s%%%%99991 %s end return s end",nest and "end" or "") end
w[[local function show(v) if math.type(v)=="float" then return ("%%.13gf"):format(v) end return (tostring(v):gsub("%%f[%%w]0[x0]%%x%%x%%x%%x+","@")) end]]
for f=1,nf do w("do local last for it=1,%d do if it%%%%%d==1 then reset() end local sA,sB,sD,i1,i2={},{},{},mt1.__index,mt2.__index for k,v in pairs(A) do sA[k]=v end for k,v in pairs(B) do sB[k]=v end",P{40,80,150},P{2,2,9})
 w(" local ok,r=pcall(f%d,O[1],O[%d],O[3],%d,it>%d and it%%%%14 or -1,it>%d and 'm1' or 'zz')",f,P{2,2,3,1},R(4,14),P{5,20,35},P{10,30,60})
 w(" local q=show(ok)..show(r)..show(O[1].x)..show(O[2].y) if q~=last then print(%d,it,q) last=q end for k in pairs(sA) do A[k]=sA[k] end for k in pairs(sB) do B[k]=sB[k] end mt1.__index,mt2.__index=i1,i2 end end",f) end
print((table.concat(o,"\n"):gsub("%%%%","%%")))
