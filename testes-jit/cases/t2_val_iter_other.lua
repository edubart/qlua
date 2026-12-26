-- the value compiler begins within a loop whose iterator was no Lua function when a
-- check failed there: a table with '__call', a C closure, another C function
local function range(n) return function(s, c) if c < s then return c + 1 end end, n, 0 end
local other = function(s, c) if c < s then return c + 2 end end
local function test(mid)
  local g = load "local it, n = ... local s = 0; for i in it, n, 0 do s = s + i end return s"
  local r = range(1)
  for k = 1, 400 do g(r, 20) end
  local a, b, c = g(r, 9), g(other, 9), g(mid, 9)
  for k = 1, 400 do g(other, 20) end
  print(a, b, c, g(r, 9), g(other, 9), g(mid, 9))
end
test(setmetatable({}, {__call = function(_, s, c) if c < s then return c + 3 end end}))
local n = 0
test(coroutine.wrap(function()
  while true do n = n + 1; coroutine.yield(n % 9 ~= 0 and n or nil) end end))
test(string.byte)
test(other)
