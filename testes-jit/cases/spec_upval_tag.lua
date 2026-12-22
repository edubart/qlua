-- Tier-2 typed upvalue loads (an inlined callee's: mutant t2.upval.tag, the loop's own: t2.upv.itag, t2.upv.ftag):
-- a numeric loop reads upvalues whose types change between calls (int,
-- float, string, nil), so a region compiled with one type must deopt
-- on the next; every result of every call is printed.  Also tail calls
-- with fewer arguments than parameters into frames whose slots hold
-- stale values (mutant t1.tailcall.nilfill).
local u, w = 1, 0.5
local function f(n)
  local s, t = 0.0, 0.0
  for i = 1, n do s = s + u * i; t = t + w * i end
  return s, t
end
local types = { 2, 0.25, "3", 7, -0.0, 1e300, math.maxinteger, nil, 5 }
for k = 1, 90 do
  u = types[k % #types + 1]
  w = (k % 4 == 0) and 3 or 0.5
  print(k, pcall(f, 30 + k % 5))
end

local function p3(a, b, c) return tostring(a) .. tostring(b) .. tostring(c) end
local function p5(a, b, c, d, e) local x = d; return tostring(a) .. tostring(x) .. tostring(e) end
local function g1(x) local p, q, r, s, t = "P", "Q", "R", "S", "T"; return p3(x) end
local function g2(x, y) local p, q, r, s, t = {}, 1.5, "R", 9, true; return p5(x, y) end
for k = 1, 80 do print(k, g1(k), g2(k, -k)) end
