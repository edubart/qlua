-- a new object whose class is one of two, and another new object of the class whose
-- method is called: that is the example for the class only (t2.val.newex)
local V, W = {}, {}; V.__index = V; W.__index = W
function V.get (a) return a.x end
function W.get (a) return a.x * 2 + 1 end
local kept
local function f (n)
  local s = 0
  for i = 1, n do
    local c = i % 2 == 0 and V or W
    local v = setmetatable({z = i, u = 1, x = i}, V)
    local w = setmetatable({z = i, u = 1, x = i}, W)
    local o = setmetatable({x = i, y = 1}, c)
    kept = v; kept = w; kept = o
    s = s + o:get() + o.y + v:get() + w:get()
  end
  return s
end
for t = 1, 9 do
  print(f(t * 30), kept.y, kept.z)
end
