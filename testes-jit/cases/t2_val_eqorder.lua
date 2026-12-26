-- '__eq' gets its operands in their order, also when the second one may be nil
-- (t2.val.eqorder)
local M = {__eq = function (a, b) return a.n < b.n end}
local x, y = setmetatable({n = 1}, M), setmetatable({n = 2}, M)
local list = {}
for i = 1, 60 do list[i] = {o = i % 3 ~= 0 and y or nil} end
local function f (n)
  local s = 0
  for i = 1, n do
    local c = list[i].o
    s = s + (x == c and 1 or 100) + (c == x and 10000 or 1000000)
  end
  return s
end
for t = 1, 12 do print(f(t * 5)) end
