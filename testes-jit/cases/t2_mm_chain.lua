-- Regions: 'o:a():b()' with '__index' functions.  What the first method
-- returns is in a register of its dead frame, which is where the frame of the
-- '__index' function of the second call goes: 'lowmm' must look for the object
-- after it gave the copies of these slots their values, not before.
-- (The third function: the same for an object with a known method, 'mmagain'.
-- Only the self-check of regions sees that one.)
local P = {}
function P.next (o, i) return o.nxt end
function P.get (o) return o.v end
function P.deep (o) local t = o.nxt; local g = t:get(); return t end
local mt = {__index = function (t, k) return P[k] end}
local a, b = setmetatable({v = 1}, mt), setmetatable({v = 20}, mt)
a.nxt = b; b.nxt = a

local function chain (o, n)
  for i = 1, n do o = o:next(i):next(i) end
  return o.v
end
local function value (o, n)
  local s = 0
  for i = 1, n do s = s + o:next():get() + o:next():next():get() * i end
  return s
end
local function known (o, n)
  local s = 0
  for i = 1, n do
    local x = o:deep()
    s = s + x:get() + x:get()
    o = x
  end
  return s
end
for it = 1, 60 do
  print(pcall(chain, a, 9))
  print(pcall(value, a, 9))
  print(pcall(known, a, 9))
end
