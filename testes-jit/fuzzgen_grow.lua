-- constructors of up to seven names, whose tables then get more names, lose
-- some, or become weak, while loops read and store their fields
local _, R, _, P, finish = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
local all={} for i=1,26 do all[i]=string.char(96+i) end for i=1,20 do all[#all+1]="nm"..i end
local function take(n) local t={} for i=1,n do t[i]=table.remove(all,R(#all)) end return t end
local base,late=take(R(1,7)),take(R(1,6))
local b={} for i,n in ipairs(base) do b[i]=n.."=i"..(R(3)==1 and "" or "+0."..({"5","25","125"})[R(3)]) end
P("local function mk(i) local t={"..table.concat(b,",").."} ")
for i=1,R(0,2) do P(" if i%"..R(2,5).."=="..R(0,1).." then t."..late[R(#late)].."=i+0.5 end") end P(" return t end")
local lk={} for i,n in ipairs(late) do lk[i]="'"..n.."'" end P("local late={"..table.concat(lk,",").."}")
local add={"p.@=i+0.5","p[late[i%#late+1]]=i+0.5","rawset(p,late[i%#late+1],i+0.5)","p['x'..i%7]=i","p.@=nil p.@=i","if i%2==0 then p.@=i+0.5 else p.@=i end","p.@=nil","p.$=nil","p.$=i+0.5","for k in pairs(p) do p[k]=nil end","p[i]=i","setmetatable(p,W)","p[1]=2","p.$=nil p.@=i+0.5 p.$=i+1.5"}
P"local W={__mode='kv',__index=function(t,k) return #k end} local A={"
for i=1,R(2,6) do P(" function(p,i) "..add[R(#add)]:gsub("@",function() return late[R(#late)] end):gsub("%$",function() return base[R(#base)] end).." end,") end P"}"
P"local function n(v) return v or 0.5 end"
for f=1,2 do P("local function f"..f.."(ps,s) for i=1,#ps do local p=ps[i]")
 for k=1,R(2,9) do local x=R(4)==1 and late[R(#late)] or base[R(#base)]
  P(R(5)==1 and ("p.%s=n(p.%s)+1"):format(x,x) or R(6)==1 and ("p.%s=(p.%s or 0)*0.5"):format(x,x) or R(9)==1 and ("pcall(A[i%#A+1],p,i)") or ("s=s+n(p.%s)"):format(x)) end
 P" end return s end" end
P"local function dump(p) local s=0 for _,k in ipairs(late) do s=s*1.25%1000+(rawget(p,k) or 7.5) end"
for _,n in ipairs(base) do P(" s=s*1.5%1000+n(rawget(p,'"..n.."'))") end P" return s end"
P("for r=1,"..R(20,70).." do local ps={} for i=1,"..R(4,20).." do ps[i]=mk(i) end local s=f1(ps,0.0) for i=1,#ps,"..R(1,5).." do A[(i+r)%#A+1](ps[i],i) end")
if R(3)==1 then P"for i=1,#ps do local s0=dump(ps[i]) A[(i+r)%#A+1](ps[i],i) s=s+s0 end s=f2(ps,s)" end
P("local a,b=pcall(f1,ps,s) local c,d=pcall(f2,ps,0.0) print(r,s,a,b,c,d) for i=1,#ps do io.write(dump(ps[i]),' ') end print() if r%"..R(2,9).."==0 then collectgarbage() end end")
finish()
