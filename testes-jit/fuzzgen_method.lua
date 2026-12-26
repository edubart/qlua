-- loops that call methods found through chains of classes, while methods,
-- '__index', metatables and the objects change in every way there is: by
-- name, rawset, next, load, coroutines, finalizers, collections; also
-- methods of strings, files, numbers and nil
local _, R, pick, w, finish = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
local NC=pick{1,2,3,4,6,10,30,120}
local NN=pick{1,2,3,5,8,40}
w("local NC,NN="..NC..","..NN)
w[[
local C,N,ob,P={},{},{},{}
for i=1,NN do N[i]="nm"..i end
local acc,gsub=0,string.gsub
local function v2n(v) return type(v)=='number' and v or type(v)=='string' and #v or v==nil and 3 or v==true and 5 or 7 end
local function add(v) acc=(acc*31+v2n(v))%1000003 return acc end
local function mkf(v)
  local k=v%7
  if k==0 then return function(self,x) return v+x end
  elseif k==1 then return function(self,x) return v end
  elseif k==2 then return function(self,x) return (type(self)=='table' and rawget(self,'x') or 1)+v end
  elseif k==3 then return load("return function(self,x) return "..v.."-x end")()
  elseif k==4 then return function(self,...) return select('#',...)+v end
  elseif k==5 then return function(self,x) acc=(acc+v)%1000003 return acc end
  else local n=0 return function(self,x) n=(n+x)%100 return n+v end end
end
local F={} for i=1,40 do F[i]=mkf(i*3) end
F[41]=type F[42]=rawlen F[43]=tostring and function(s) return v2n(s) end F[44]=setmetatable({},{__call=function(self,o,x) return x+1 end})
F[45]=3 F[46]=rawequal F[47]=math.type
local mtC=setmetatable({},{__mode='k'})
]]
w("local function cls(i) local c={} C[i]=c "..pick{"c.__index=c","c.__index=c","c.__index=c","local d={} c.__index=d c=d"})
w(" for j=1,NN do if (i*"..R(7).."+j*"..R(9)..")%"..pick{1,2,3,5}.."==0 or i==1 then c[N[j]]=F[(i*"..R(13).."+j)%"..pick{40,40,40,44}.."+1] end end")
w(pick{" if i>1 then setmetatable(c,C[i-1]) end"," if i>1 then setmetatable(c,C[i//2]) end"," if i>1 then setmetatable(c,C[1]) end",""," if i>1 then setmetatable(c,{__index=C[i-1]}) end"," if i>1 then setmetatable(c,C[(i-1)%3+1]~=c and C[(i-1)%3+1] or nil) end"})
w" return C[i] end"
local NO=pick{1,2,3,5,8,130}
w("local NO="..NO)
w("local function mko(i) local k=(i*"..R(5)..")%NC+1 local o=setmetatable({x=i},C[k]) "..pick{"","","if i%3==0 then o[N[1]]=F[2] end","if i%3==0 then o[N[1]]=F[2] o[N[1]]=nil end","if i==2 then o='str' end if i==3 then o=io.stdout end","if i==2 then o='a long string '..('x'):rep(50) end","if i==4 then o=5 end if i==5 then o=nil end"}.." ob[i]=o or false return o end")
w("local function init() for i=1,NC do C[i]=nil end for i=1,NC do cls(i) end for i=1,NO do mko(i) end end init()")
w("local smt=getmetatable'' local sidx=smt.__index local fmt=getmetatable(io.stdout) local fidx=fmt.__index")
w("for j=1,NN do string[N[j]]=F[j%40+1] fidx[N[j]]=F[(j+3)%41+1] end")
local function cl() return "C["..R(NC).."]" end
local function ho() return pick{cl(),cl(),cl(),cl()..".__index","ob["..R(NO).."]","string","fidx"} end
local function nm() return "nm"..R(NN) end
local function fv() return pick{"F["..R(47).."]","F["..R(40).."]","F["..R(40).."]","F["..R(40).."]","nil","nil","F[1]","mkf("..R(50)..")","{}","'s'"} end
local function ix() return pick{cl(),cl(),cl(),"nil","function(t,k) return F["..R(40).."] end","{"..nm().."="..fv().."}","setmetatable({},"..cl()..")","string","'q'"} end
local ch={
 function() local h,n,f=ho(),nm(),fv() return (pick{"%1.%2=%3","%1.%2=%3","%1.%2=%3","rawset(%1,'%2',%3)","local c,q=%1,'%2' c[q]=%3","load('local c,f=... c.%2=f')(%1,%3)","coroutine.wrap(function() %1.%2=%3 end)()","setmetatable({},{__gc=function() %1.%2=%3 end}) collectgarbage()","for a,b in next,%1 do if a=='%2' then %1[a]=%3 end end","do local x <close> =setmetatable({},{__close=function() %1.%2=%3 end}) end","%1.%2=nil %1.%2=%3","%1.%2=%1.%2"}:gsub("%%(%d)",{["1"]=h,["2"]=n,["3"]=f})) end,
 function() return cl()..pick{".__index=","['__'..'index']="}..ix() end,
 function() return cl()..pick{".__index=","['__'..'index']="}..ix() end,
 function() return "rawset("..cl()..",'__index',"..ix()..")" end,
 function() return "setmetatable("..cl()..","..pick{"nil",cl(),"{__index="..ix().."}","{__index="..cl().."}"}..")" end,
 function() return "setmetatable("..cl()..",{__mode='v'}) C["..R(NC).."]."..nm().."=mkf(9) collectgarbage()" end,
 function() return "ob["..R(NO).."]=setmetatable({x=3},"..cl()..")" end,
 function() return "setmetatable(ob["..R(NO).."],"..pick{cl(),cl(),"nil"}..")" end,
 function() return "ob["..R(NO).."]="..pick{"'zz'","io.stdout","7","false","('b'):rep(60)","setmetatable({},{__index=string})","setmetatable({},smt)","setmetatable({},fmt)",cl()} end,
 function() local i=R(NC) return "for i=1,NO do if type(ob[i])=='table' and getmetatable(ob[i])==C["..i.."] then ob[i]=false end end C["..i.."]=nil collectgarbage() cls("..i..") for i=1,NO do if ob[i]==false then ob[i]=setmetatable({x=i},C["..i.."]) end end" end,
 function() return "for i=1,NC do C[i]=nil end for i=1,NO do ob[i]=nil end collectgarbage() init()" end,
 function() return "collectgarbage("..pick{"","'step'","'generational'","'incremental'"}..")" end,
 function() return "debug.setmetatable("..pick{"5","nil","false"}..","..pick{"nil",cl(),"{__index="..cl().."}"}..")" end,
 function() return pick{"smt","fmt"}..".__index="..pick{cl(),"sidx","fidx","{}","nil"} end,
 function() return "smt.__index=sidx fmt.__index=fidx" end,
 function() return "do local c="..cl().." for q=1,40 do c['z'..q]=q end for q=1,40 do c['z'..q]=nil end end" end,
 function() return "local c="..cl().." c.__len=function() return 9 end add(#ob["..R(NO).."]) c.__len=nil" end,
 function() return cl()..".__newindex="..pick{"nil","function(t,k,v) rawset(t,k,v) end",cl()} end,
 function() return "local c="..cl().." local s={} for k,v in next,c do s[k]=v end for k in next,s do c[k]=nil end collectgarbage() for k,v in next,s do c[k]=v end" end,
}
w"local fs={}"
local nf=R(8,16)
for i=1,nf do w("fs["..i.."]=function() "..pick(ch)().." end") end
w("local nop=function() end")
local nr=R(1,2)
for r=1,nr do
 w("local function run"..r.."(n,m,t,p,...) local s,e=0,0 local a1,a2,a3,a4,a5=1,2,3,4,5 local co=coroutine.wrap(function() while true do for q=1,#fs do coroutine.yield() pcall(fs[q]) end end end)")
 w(pick{"for i=1,n do","for i=1,n do","for i=n,1,-1 do","local i=0 while i<n do i=i+1"})
 w(" local o=t["..pick{"i%#t+1","1","i%2+1"}.."] or p")
 local function c1() return pick{"o","o","o","p","q"}..":"..nm().."("..pick{"i","1","i,2","s"}..")" end
 w(" local q=t[(i+1)%#t+1] or o")
 local function st()
  local r=R(17)
  if r<=6 then return "s=s+v2n("..c1()..") s=s%1000003"
  elseif r==7 then return "add("..c1()..")"
  elseif r==8 then return "local ok,x=pcall(function() return "..c1().." end) s=(s*3+v2n(x))%1000003 if not ok then print(x) end"
  elseif r==9 then return "if i%"..R(2,9).."==0 then s=s+v2n("..c1()..") end"
  elseif r==10 then return "for j=1,"..pick{"3","i%4","2"}.." do s=s+v2n("..c1()..") end"
  elseif r==11 then return "if i%m==0 then co() end"
  elseif r==12 then return "if i%"..pick{"2","m","7"}.."==0 then "..cl().."."..nm().."="..fv().." end"
  elseif r==13 then return "local cc="..ho().." cc."..nm().."=F[i%40+1]"
  elseif r==14 then return "local cc,k="..cl()..",N[i%NN+1] cc[k]=F[i%"..pick{"2","41"}.."+1]"
  elseif r==15 then return "a1,a2,a3,a4,a5=a2+1,a3+a1,a4,a5,(a1+i)%1000 s=(s+a1%7+a2%3)%1000003 a2=a2%1000 a1=a1%1000"
  elseif r==16 then return "p=o"
  else return "pcall(i%m==0 and fs[(i//m)%#fs+1] or nop)" end
 end
 for _=1,R(2,6) do w("  "..st()) end
 w("  pcall(i%m==0 and fs[(i//m)%#fs+1] or nop)") w("  s=s+v2n("..c1()..")")
 w(" s=s%1000003 end return s,a1,a2,a3,a4,a5 end")
end
w("local function runco(f,...) local co=coroutine.create(f) return coroutine.resume(co,...) end")
w("local function reset() smt.__index=sidx fmt.__index=fidx debug.setmetatable(5,nil) debug.setmetatable(nil,nil) debug.setmetatable(false,nil) init() "..(R(10)<8 and "local kc=function() return 1 end debug.setmetatable(nil,{__call=kc,__index=C[1]}) debug.setmetatable(5,{__call=kc,__index=C[1]}) debug.setmetatable(false,{__call=kc,__index=C[1]}) smt.__call=kc" or "").." end")
w("for rep=1,"..R(2,4).." do reset()")
w(" for t=1,"..pick{8,20,40}.." do local m=t<8 and 1000 or t%"..R(3,60).."+3 for r,f in ipairs{"..(nr==1 and "run1" or "run1,run2").."} do")
w("  local x=table.pack((t%2==0 and pcall or runco)(f,"..pick{20,60,100}..",m,ob,ob["..R(NO).."])) for i=1,x.n do x[i]=gsub(tostring(x[i]),'%f[%w]0[x0]%x%x%x%x+','') end smt.__index=sidx print(rep,t,r,acc,table.unpack(x,1,x.n)) if t%"..R(5,20).."==0 then pcall(fs[t%#fs+1]) end if not x[1] or x[1]=='false' then reset() end end end")
w("end")
finish()
