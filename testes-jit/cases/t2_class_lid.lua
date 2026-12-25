-- a method of the class, and objects that get a field of its name: from all
-- tables of their layout, which lacks it, or which has it with nil
local C = {}
C.__index = C
function C:area () return self.x end
local function own (o) return o.x * 100 end
local function lacks (x) return setmetatable({x = x, y = 1}, C) end
local function has (x)
  local o = setmetatable({x = x, area = own}, C)
  o.area = nil
  return o
end
local function run (objs, n)
  local s = 0
  for i = 1, n do
    local o = objs[i % 4 + 1]
    s = s + o:area() + o.x
  end
  return s
end
local function test (run, new)
  local objs = {new(1), new(2), new(3), new(4)}
  for r = 1, 6 do print(run(objs, 100 + r)) end
  objs[2].area = own
  for r = 1, 6 do print(run(objs, 100 + r)) end
end
test(run, lacks)
test(load(string.dump(run)), has)
-- the own field again, after a collection made its key dead ('revive')
local function one (o, n)
  local s = 0
  for i = 1, n do s = s + o:area() + o.x end
  return s
end
local o = has(1)
collectgarbage()
for r = 1, 300 do one(o, 100) end
print(one(o, 100))
o.area = own
print(one(o, 100))
