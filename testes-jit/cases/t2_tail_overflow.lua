-- an inlined tail call needs the room that stock Lua asks for: above the call, before
-- the frame moves down (room, ljit_r_tr.c); the depth and the line of the overflow
local function g(x)
  if x < 0 then local a1,a2,a3,a4,a5,a6,a7,a8,a9,b1,b2,b3,b4,b5,b6,b7,b8,b9 = x end
  return x+1
end
local function f(x)
  local a1,a2,a3,a4,a5,a6,a7,a8,a9,b1,b2,b3,b4,b5,b6,b7,b8,b9 = x
  return g(x)
end
local function loop(n) local s=0 for i=1,n do s=s+f(i) end return s end
for i=1,50 do loop(100) end
local function e(n) if n>0 then e(n-1) end end   -- (makes the CallInfos)
local function rec(d) if d==0 then e(4) return loop(4) end local r=rec(d-1) return r end
for i=1,40 do rec(2) end
local lo,hi=400000,500010
while hi-lo>1 do local m=(lo+hi)//2 if pcall(rec,m) then lo=m else hi=m end end
print(lo) print((select(2,pcall(rec,hi)):sub(1,60)))
