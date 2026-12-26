-- methods of several classes inlined at one call: each reads its own fields, also when
-- the first object is of another class, and calls that are inlined learn their functions
local V = {}; V.__index = V
local function vec(x, y) return setmetatable({x = x, y = y}, V) end
V.__sub = function (a, b) return vec(a.x - b.x, a.y - b.y) end
local A, B, C = {}, {}, {}
A.__index = A; B.__index = B; C.__index = C
function A:hit(o) local d = self.centre - o; return d.x * d.x + d.y * self.r end
function B:hit(o) if o.y > 0.5 then return self.level * o.x end end
function C:hit(o) return self.name and #self.name + o.x end
local shapes = {setmetatable({level = 2}, B)}
for i = 1, 6 do shapes[#shapes + 1] = setmetatable({centre = vec(i + 0.5, 1.5), r = i}, A) end
shapes[#shapes + 1] = setmetatable({name = "abc"}, C)
local function best(o)
  local b, at
  for i, s in ipairs(shapes) do
    local t = s:hit(o)
    if t and (not b or t < b) then b, at = t, s end
  end
  return b, at
end
local function run(n)
  local s = 0
  for i = 1, n do
    local b, at = best(vec(i % 7 + 0.25, i % 3))
    s = s + b + (at.r or 0.5) + (at:hit(vec(1, 1)) or 0)
  end
  return s
end
for i = 1, 8 do print(run(100 + i)) end
shapes[3], shapes[1] = shapes[1], shapes[3]
for i = 1, 3 do print(run(100 + i)) end
