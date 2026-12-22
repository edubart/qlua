-- tier 2: an upvalue of an INLINED callee, which has more of them than the
-- function around it, changes its type: 'loadtype' (ljit_r_tr.c) only knows
-- the closure of the region, and must not be asked
local a, b, c, d, e, x = 1, 2, 3, 4, 5, 1
local function get(k) return a + b + c + d + e + x * k end
local function set(v) x = v end
local function run(g, n)
  local s = 0
  for i = 1, n do s = s + g(i) end
  return s
end
for r = 1, 40 do
  if r == 12 then set(0.5) elseif r == 25 then set(3) elseif r == 33 then set(1.25) end
  print(run(get, 60))
end
