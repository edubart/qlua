-- a field, and a method, that the first tier has found at two places before the region is
-- compiled: read and stored by name, and called, for objects of both kinds and of a third
local A, B, C = {}, {x1 = 1, x2 = 2, x3 = 3}, {}
A.__index = A; B.__index = B; C.__index = C
function A:get (k) return self.v + k end
function B:get (k) return self.v - k end
function C:get () return self.v end

local function make (i)
  if i % 2 == 0 then return setmetatable({v = i, n = 0}, A) end
  return setmetatable({p = 1, q = 2, r = 3, n = 0, v = i}, B)
end

local function run (t)
  local s = 0
  for i = 1, #t do
    local o = t[i]
    s = s + o.v + o:get(i)
    o.n = s
    if o.w then s = s + o.w end
  end
  return s
end

local t = {}
for i = 1, 40 do t[i] = make(i) end
local s = 0
for _ = 1, 30 do s = s + run(t) end
print(s)
t[7] = setmetatable({v = 0.5, n = true, w = 3}, C)
t[8] = setmetatable({v = 2, w = 1}, A)
t[9] = setmetatable({}, {__index = {v = 4, get = function () return 10 end},
                         __newindex = function (o, k, v) rawset(o, "m", k) end})
for _ = 1, 30 do s = s + run(t) end
print(s, t[7].n, t[8].n, rawget(t[9], "n"), t[9].m)
A.get = function (o, k) return o.v * k end
print(run(t))
B.get = nil
print(pcall(run, t))
