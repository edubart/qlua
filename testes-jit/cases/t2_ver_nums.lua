-- tier 2: when a version learns that a field has integers and floats by turns,
-- it learns the same of the others whose checks saw both ('num').  Only with
-- the usual threshold: a check may fail 256 times before a version is made
local function norm (o)
  local a = o.x * 0.5
  if o.k then a = a + o.y * 0.25 else a = a - o.z * 0.125 end
  for i = 1, 3 do a = a * 0.5 + i end
  return a
end
local objs = { {x = 1.5, y = 2, z = 3, k = true}, {x = 1, y = 2.5, z = 4},
               {x = 2.5, y = 3.5, z = 0.5}, {x = 7, y = 1, z = 2, k = true},
               {x = 1.25, y = 3.25, z = 2.0, k = true}, {x = 8, y = 1, z = 2.5} }
local s = 0.0
for i = 1, 30000 do
  local _, v = pcall(norm, objs[i % 6 + 1])  -- (not inlined)
  s = s + v
end
print(s)
-- one of them has something else by then
objs[2].z, objs[1].y = "4", "2"
for i = 1, 3000 do
  local _, v = pcall(norm, objs[i % 6 + 1])
  s = s + v
end
print(s)
-- the fields of a sum, all learned with the same type first; the sum itself is a float for good
local O = {}
for q = 1, 10 do
  O[q] = {}
  for k = 1, 5 do O[q][("abcde"):sub(k, k)] = (q + k) % 3 == 0 and q or q + 0.5 end
end
local function f (o) return o.a + o.b * 2 + o.c + o.d * 2 + o.e end
s = 0
for i = 1, 60000 do s = s + f(O[i % 10 + 1]) end
print(s)
