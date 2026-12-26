-- the class of objects loses its metatable, which led to the methods of its parent
-- mutate: t2.class.nomt
local function class (base)
  local c = {}; c.__index = c
  return setmetatable(c, base and {__index = base})
end
local Base = class(); function Base.val (o) return o.v end
local Mid = class(Base)
local function sum (l) local s = 0; for i = 1, #l do s = s + l[i]:val() end return s end
local l = {}; for i = 1, 40 do l[i] = setmetatable({v = i}, Mid) end
local mt = getmetatable(Mid)
for r = 1, 3 do
  for k = 1, 4 do sum(l) end
  setmetatable(Mid, nil); print(pcall(sum, l))
  setmetatable(Mid, mt); print(pcall(sum, l))
end
