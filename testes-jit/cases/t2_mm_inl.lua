-- Regions: an '__index' function is inlined although its other branch (which
-- has a call and a loop) runs too, for other keys.
-- decide: deopts 0; inlined: compiled 2, entries 30
local methods = {}
function methods.get (o, i) return o.v[i] end
local MT = {__index = function (o, k)
  local m = methods[k]
  if m then return m end
  if type(k) == "number" then
    local s = 0
    for i = 1, k do s = s + select("#", i, k) end
    return s
  end
end}
local function sum (o, p, n)
  local s = 0
  for i = 1, n do s = s + o:get(i) * p:get(1) end
  return s
end
local function new (n)
  local t = {}
  for i = 1, n do t[i] = i end
  return setmetatable({v = t}, MT)
end
local a, b = new(20), new(20)
for it = 1, 30 do print(sum(a, b, 20), a[it % 4 + 1]) end
