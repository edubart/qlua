-- fields that an object inherits, or lacks, where a class of its chain has too many names
-- for a layout number (more than 16)
local Base = {}; Base.__index = Base
for i = 1, 20 do Base["m" .. i] = function(self, x) return x + i end end
Base.size = 3
local Class = setmetatable({kind = "c"}, Base); Class.__index = Class
local function new(o) return setmetatable(o, Class) end
local function use(o, x)
  if o.limit then x = x + o.limit end
  if o.kind == "c" then x = x + o.size end
  return o:m7(x) + (o.scale or 1)
end
local objs = {new{a = 1}, new{a = 1, limit = 10}, new{size = 7}, new{b = 2, scale = 0.5}}
local s = 0
for i = 1, 300 do
  if i == 200 then Base.limit = 100 end          -- now it is there after all
  if i == 230 then Base.limit = nil end
  if i == 250 then Class.kind = nil end
  if i == 270 then Base.size = 2.5 end
  s = s + use(objs[i < 100 and 1 or i % 4 + 1], i)
  if i % 25 == 0 then print(i, s) end
end
-- the chain ends in a function
setmetatable(Base, {__index = function(_, k) return k == "limit" and 1000 or nil end})
for i = 1, 100 do s = s + use(objs[i % 4 + 1], i) end
print(s)
