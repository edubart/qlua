-- a return hook set by a metamethod inside an inlined function with '...'
local gl,gi=debug.getlocal,debug.getinfo
local names,out={},{}
local function show(v) return type(v)=="number" and ("%.12g"):format(v) or type(v)=="string" and v or type(v)=="boolean" and tostring(v) or type(v) end
local function loc(l) local f=gi(l+1,"fl") if not f then return "" end local o={(names[f.func] or "?")..f.currentline}
 for i=1,60 do local n,v=gl(l+1,i) if not n then break end if n:sub(1,1)~="(" then o[#o+1]=n.."="..show(v) end end
 for i=1,9 do local n,v=gl(l+1,-i) if not n then break end o[#o+1]="v"..i.."="..show(v) end return table.concat(o," ") end
local function rec(l) if #out<400 then out[#out+1]=loc(l+1).."|"..loc(l+2).."|"..loc(l+3) end end
local hk=0
local function hook(e) hk=hk+1 if #out<400 then out[#out+1]=e:sub(1,1)..loc(2) end end
local mt={} mt.__add=function(a,b) rec(2) return type(b)=="number" and b or 1 end mt.__mul=function(a,b) rec(2) return 2.5 end
mt.__index=function(t,k) rec(2) return 3 end mt.__newindex=function(t,k,v) rec(2) end mt.__lt=function() rec(2) return true end mt.__le=mt.__lt
mt.__len=function() rec(2) return 4 end mt.__concat=function() rec(2) return "c" end mt.__unm=function() rec(2) return -1 end
local MM=setmetatable({},mt)
local HM=setmetatable({},{__add=function(a,b) debug.sethook(hook,"r",6) return 1 end,__index=function() debug.sethook() return 2 end,__mul=function() return 1 end,__lt=function() return false end,__le=function() return true end,__unm=function() debug.sethook() return 0 end,__len=function() return 1 end,__concat=function() return "h" end})
local g0=0
local function h1(t,i,p,...) p=p or 1 local s,u=0,{} local q,r=... q=q or 1 r=r or 2 local x1=r if r<i then local x2=(x1 - x1)%97 s=(s+q+(t[i]+1)*p)%1009 end local x3=(x1 + s)%97 s=(t[i]*2+s*p)%1009 return s+q end names[h1]='h1'
local function h2(t,i,p) p=p or 1 local s,u=0,{} s=(s+s)%1009 s=(s+i+(t[i]+1)*p)%1009 local x4=h1(t,i,i)%50 if i%19==0 then local f=function() s=s+1 return s end s=f() end return s+s end names[h2]='h2'
local function h3(t,i,p) p=p or 1 local s,u=0,{} s=(t[i]*2+p*s)%1009 if p<i then local x5=(i - p)%97 s=(s+i+(t[i]+1)*i)%1009 end local x6=h2(t,i,p)%50 s=s+(t[i]<p and s or x6) return s+p end names[h3]='h3'
local function f1(t,n,u) local s=0 for i=1,n do s=s+(s*2)*3 s=s%1013
  if i%10==0 then local f=function() s=s+1 return s end s=f() end end return s end names[f1]='f1'
local function f2(t,n,u) local s=0 for i=1,n do for x7=1,3 do s=(s+x7*i)%1009 end
  s=(s+h1(t,i,s,i,s))%1009
  local x8=(i + s)%97
  local x9=(i + x8)%97
  s=s+(x9*2)*3 s=s%1013 end return s end names[f2]='f2'
local function f3(t,n,u) local s=0 for i=1,n do do if i%18==0 then local f=function() s=s+1 return s end s=f() end s=(s+i)%1009 s=s+i end
  do s=(s+i)%1009 u[i]=i if s<i then local x10=(i * s)%97 s=s+(i*2)*3 s=s%1013 end s=s+i end end return s end names[f3]='f3'
for r=1,10 do for k,f in ipairs{f1,f2,f3} do local t,u={},{} for i=1,45 do t[i]=i end
 if r>5 then t[19]=MM if r%2==0 then t[10]=HM t[39]=HM end end if r==9 then u=MM end
 local ok,v=pcall(f,t,40,u) debug.sethook() print(r,k,ok,show(v),#out,hk) print(table.concat(out,"\n")) out={} end end
