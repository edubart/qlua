-- An upvalue of an inlined function that the loop keeps, and a store to a table by a
-- key that is not always an integer: the self-check took the value for lost.
local up=1
local function m1(o) return o.x end
local function m2(o) return o.x*2 end
local function mk(n) return function(o) up=up+n return o.x+n end end
local A={name=1,put=m2} A.__index=A
local B={name=2,put=m1} B.__index=B
local uv=m1
local function uf(o) return uv(o) end
G2=m2
local function run2(p,q,N) local s,tt=0,{} for i=1,N do
s=s+G2(q)
s=s+p:put()
local t=s%7 ..':'..i%9 ..p.x s=s+#t tt[t]=(tt[t] or 0)+1
s=s+uf(q)
 s=s%100003 end local c=0 for k,v in pairs(tt) do c=c+#k*v end return s,c end
for rep=1,4 do
local o1,o2,o3=setmetatable({x=1},A),setmetatable({x=2,y=1},B),setmetatable({x=3},B)
for t=1,3 do print(run2(o1,o3,60)) end
for t=1,3 do print(run2(o3,o2,130)) end
end
