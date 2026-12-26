-- 'self' of a '__call' moves its arguments up by one: one more than it takes, a table, then
-- lay above all slots of the region, and was stored there again after its register had
-- another value; the collector found it in the frame of a later call
local max = math.max
local tabs = {{1}, {2}, {3}, {4}}
local N = 0
local C = setmetatable({}, {__call = function (self, a, b) return b end})
local O1 = setmetatable({}, {__call = function (self, a)
  local f = function () return a end   -- never inlined
  return f()
end})
local O3 = setmetatable({}, {__index = function ()   -- (called above all slots of the frame)
  N = N + 1
  if N % 7 == 0 then collectgarbage() end
end, __call = function (self, a, b)
  local z = self.z
  local f = function () return a end   -- never inlined
  if N < 0 then f(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16) end
  return 1
end})
local O2 = setmetatable({}, {__call = function (self, ...) local a, b = 1, 2 return O3(...) end})
local function run (n)
  local s, a = 0, tabs[1]
  for i = 1, n do
    s = s + max(1, 2, 2, 2, 2, C(1, 2, a))
    O1(i)
    O2()
    s = s + i
    a = tabs[i % 4 + 1]
  end
  return s
end
for _ = 1, 3 do print(run(200)) end
