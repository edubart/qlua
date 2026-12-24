-- tier 2: a loop over objects of several classes.  The types in each method
-- are guessed from objects of its own class, and what is an integer in one and
-- a float in another object is any number at once: few versions, few failures
-- decide: entries 47; deopts 34;
local function class(area, grow)
  local C = {area = area, grow = grow}
  C.__index = C
  return C
end
local Rect = class(function(o) return o.w * o.h end, function(o, k) o.w = o.w + k end)
local Disc = class(function(o) return o.r * o.r * 3.25 end, function(o, k) o.r = o.r + k end)
local Line = class(function(o) return o.w // 2 end, function(o, k) o.w = -o.w end)
local list = {
  setmetatable({w = 2, h = 3}, Rect), setmetatable({r = 1.5}, Disc),
  setmetatable({w = 7}, Line), setmetatable({w = 2.5, h = 3}, Rect),
  setmetatable({r = 2}, Disc), setmetatable({w = 9}, Line),
  setmetatable({w = 1, h = 0.5}, Rect), setmetatable({r = 4}, Disc),
}
local function run(n)
  local s = 0
  for i = 1, n do
    for _, o in ipairs(list) do
      s = s + o:area()
      o:grow(i % 2)
    end
  end
  return s
end
print(run(3), run(600))
list[2].r = "2"; list[5] = setmetatable({w = 1 << 40, h = 1 << 40}, Rect)
print(run(200))
