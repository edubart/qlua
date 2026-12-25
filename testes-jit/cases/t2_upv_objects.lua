-- methods of an object in an upvalue of the function that runs: loops keep it
-- decide: deopts 25;
local C, D = {}, {}
C.__index = C; D.__index = D
function C:get (k) return self.v * k end
function D:get (k) return self.v + k end
local o = setmetatable({v = 1.5}, C)
local p = setmetatable({q = o, v = 2}, D)
local function run (m)
  local s = 0
  for j = 1, m do for i = 1, 20 do s = s + o:get(i) end end
  return s
end
-- the loop starts with another load, whose value is the object
local function first (r, m)
  local s = 0
  for i = 1, m do s = s + r.q:get(i) + r.v end
  return s
end
-- the loop puts another object there
local function swap (m, x)
  local s, old = 0, o
  for i = 1, m do
    s = s + o:get(i)
    if i % 5 == 0 then o = x end
    s = s + o:get(i)
  end
  o = old
  return s
end
for k = 1, 60 do
  local a, b, c = run(3), first(p, 20), swap(20, k % 2 == 0 and p or o)
  if k % 20 == 0 then print(a, b, c) end
end
o = p; print(run(3), first(p, 20))
o = nil; print(pcall(run, 3))
o = "x"; print(pcall(run, 3))
C.get = function (self, k) return k end
o = setmetatable({}, C); print(run(3))
