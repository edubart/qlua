-- tier 2: a field that is an integer in one object and a float in the next
-- is learned as a number at once where its check fails by turns ('byturns';
-- from threshold 4 on: 10 instead of 11 versions there), one that has
-- changed for good, as its new type.
local function norm (o)
  local x, y, z = o.x, o.y, o.z
  local a = x * 0.5 + y * 0.25 + z
  for i = 1, 3 do
    a = a * 0.5 + (x * i) * (y + i) - (z - i) * (x + y) + (y * z) * 0.125
    a = a * 0.5 + (y * i) * (z + i) - (x - i) * (y + z) + (z * x) * 0.125
    a = a * 0.5 + (z * i) * (x + i) - (y - i) * (z + x) + (x * y) * 0.125
  end
  return a
end
local objs = { {x = 1.5, y = 2, z = 3}, {x = 1, y = 2.5, z = 4},
               {x = 2.5, y = 3, z = 0.5}, {x = 7, y = 1.25, z = 2} }
local s = 0.0
for i = 1, 600 do
  local _, v = pcall(norm, objs[i % 4 + 1])  -- (not inlined)
  s = s + v
end
print(s)
-- once an integer, from then on a float
local function add (o, v) o.n = o.n + v; return o.n end
local acc = {n = 0}
for i = 1, 400 do s = s + add(acc, i * 0.5) end
print(s, acc.n, math.type(acc.n))
