-- objects of a class that is made again for each call: regions want to know that
-- its metatable has no '__mode', and 'setmetatable' of tier 1 notes that
-- ('f_setmetatable'); without it the region is given up
-- decide: entries 118; deopts 1;
collectgarbage("stop")  -- (a collection would note it too)
local function f (n)
  local A = {}
  A.__index = A
  function A.new (x) return setmetatable({x = x}, A) end
  function A:get () return self.x end
  local s = 0
  for i = 1, n do
    local o = A.new(i)
    s = s + o:get()
  end
  return s
end
local s = 0
for k = 1, 40 do s = s + f(100 + k) end
print(s)
