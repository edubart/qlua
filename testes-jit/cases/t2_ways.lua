-- Ways through a loop that do not all make the same checks: methods called
-- behind conditions, and an inner loop whose exit is never taken.
-- decide: compiled 10, rejected 0; entries 380; deopts 1;
local C = {}; C.__index = C
function C:get (i) return self.v + i end
function C:put (i) self.v = self.v + i end
local function new (v) return setmetatable({v = v}, C) end

local function f (n)
  local o, s = new(1), 0
  for i = 1, n do
    if i % 2 == 0 then s = s + o:get(i) end
    if i % 3 == 0 then o:put(1) end
    if i % 5 == 0 then s = s - o:get(1) end
  end
  return s
end

local function g (n, lim)
  local o, p, s = new(1), new(2), 0
  for i = 1, n do
    if i == lim then p = setmetatable({v = 5}, {__index = {get = function (_, i) return -i end}}) end
    if i % 2 == 0 then s = s + o:get(i) elseif i % 3 == 0 then s = s + p:get(2) else s = s ~ o:get(1) end
  end
  return s
end

local function h (n, lim)
  local a, b, c, d = 0, 0.5, 1, 1.5
  for i = 1, n do
    for j = 1, 2 do if i * j > lim then error("bad" .. j, 0) end end
    a = a + i; b = b + a; c = c ~ a; d = d + b
  end
  return a, b, c, d
end

for k = 1, 60 do f(20); g(20, 99); h(20, 99) end
print(f(500)); print(g(500, 1000)); print(g(500, 251)); print(h(500, 5000))
print(pcall(h, 500, 401)); print(pcall(h, 500, 1000))
