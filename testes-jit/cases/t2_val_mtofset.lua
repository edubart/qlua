-- getmetatable of a value of any type before and after a 'setmetatable' of the table that
-- it may be: the first answer does not hold for the second call (t2.val.mtofmt)
local N = {}
N.__index = N; N.foo = 1
local function f (n, keep, vals)
  local a, b = 0, 0
  for i = 1, n do
    local t = {i}
    keep[1] = t
    local x = keep[vals[i]]
    local m = getmetatable(x)
    setmetatable(t, N)
    local k = getmetatable(x)
    if m then a = a + 1 end
    if k then b = b + 1 end
  end
  return a, b
end
local v = {}
for i = 1, 200 do v[i] = i * 7 % 4 + 1 end
for w = 1, 6 do print(f(200, {0, 5, "x", 2.5}, v)) end
