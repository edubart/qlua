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
-- as a tail call of an inlined function, and by an '__index' that is 'rawget'
local function raw (t) t.x = nil; return rawget(t, "x") end
local function h (a, n)
  local s = 0
  for j = 1, n do s = s + (raw(a) or 0); a.x = 1 end
  return s
end
local function k (b, a, n)
  local s = 0
  for j = 1, n do a.x = nil; s = s + (b.x or 0); a.x = 1; s = s + b.x end
  return s
end
local b = setmetatable({}, {__index = function (_, key) return rawget(a, key) end})
for i = 1, 20 do io.write(h(a, 100), " ", k(b, a, 100), " ") end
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
