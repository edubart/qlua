-- 'rawget' and metamethods take no inherited value after the field became nil
local function f (a, n)
  local s = 0
  for j = 1, n do
    a.x = j; a.x = nil; a.x = nil
    s = s + (rawget(a, "x") or 0)
    a.x = 1
  end
  return s
end
local a = setmetatable({x = 1}, {__index = {x = 5}})
for i = 1, 20 do io.write(f(a, 100), " ") end
print()
local mt = setmetatable({__len = false}, {__index = {__len = function () return 99 end}})
local t = setmetatable({1, 2, 3}, mt)
local len = function () return 7 end
local function g (n)
  local s = 0
  for j = 1, n do
    mt.__len = len; s = s + #t
    mt.__len = nil; s = s + #t
  end
  return s
end
for i = 1, 20 do io.write(g(100), " ") end
print()
