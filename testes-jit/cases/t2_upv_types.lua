-- the function called last had a float upvalue, the one expected now has an
-- integer there: no way leads to that node of the loop (of interest to the self-check)
local big, set = 3, 1
local function mk (k) return function (x, y) return x * k + y end end
local flt = mk(2.5)
local int = function (x, y, z) local w = (set | z) * big; return 1 end
local g = int
local function f (a, b)
  for i = 0, 8, 2 do
    b = g(i, i, i)
    a = a / b / g(i, b, i)
  end
end
local sets, fns = {[5] = 2^53, [10] = 2}, {[3] = flt, [9] = int, [21] = flt}
for r = 1, 24 do
  if sets[r] then set = sets[r] end
  if fns[r] then g = fns[r] end
  print(r, (pcall(f, 1)))
end
