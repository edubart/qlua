-- methods that are called, not inlined ('...' and a loop): the class at hand
-- is checked, whatever the call did to it before
local C, D = {name = "C"}, {name = "D"}
C.__index = C; D.__index = D
local function sum (k)
  return function (o, ...)
    local s = o.x * k
    for i = 1, select("#", ...) do s = s + (select(i, ...)) end
    if o.change then o.change = nil; o.class.get = o.new end
    return s, k
  end
end
local function run (o, n)
  local s = 0
  for i = 1, n do
    local a, b = o:get(i, 1)
    s = s + a * 3 + b
    a, b = o:get(i)
    s = s + a * 5 + b
  end
  return s
end
C.get, D.get = sum(1), sum(10)
local function new (class, x, new)
  return setmetatable({x = x, class = class, new = new, change = new and 1}, class)
end
for r = 1, 6 do print(run(new(C, r), 100)) end
print(run(new(C, 7, sum(100)), 100))        -- another method, while it runs
for r = 1, 6 do print(run(new(D, r), 100), run(new(C, r), 10)) end
local o = new(C, 8); o.get = sum(1000)      -- one of its own
for r = 1, 3 do print(run(o, 100)) end
C.get = nil
print(pcall(run, new(C, 1), 3))
