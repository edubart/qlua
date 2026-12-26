-- getmetatable and rawget of tables, of one class and of several
local A, B, C = {name = "a"}, {name = "b", more = 1}, {}
A.__index = A; B.__index = B
local objs = {setmetatable({x = 1}, A), setmetatable({x = 2, y = 3}, B), {}, setmetatable({}, C)}
local function class (t) return getmetatable(t) end
local function name (t) local m = getmetatable(t); return m and m.name end
local n = 0
for i = 1, 300 do if class(objs[1]) == A then n = n + 1 end end
for i = 1, 300 do if name(objs[i % 2 + 1]) == "a" then n = n + 1 end end
for i = 1, 300 do if class(objs[i % 4 + 1]) == nil then n = n + 1 end end
print(n)
-- t2.val.hidden: a '__metatable' comes and goes
B.__metatable = "hidden"
local h = 0
for i = 1, 400 do if class(objs[i % 2 + 1]) == "hidden" then h = h + 1 end end
B.__metatable = nil
for i = 1, 400 do if class(objs[i % 2 + 1]) == "hidden" then h = h + 1 end end
A.__metatable = false
for i = 1, 400 do if class(objs[1]) == false then h = h + 1 end end
A.__metatable = nil
for i = 1, 400 do if class(objs[1]) == A then h = h + 1 end end
print(h, class("") == getmetatable("a"), pcall(getmetatable))
-- rawget: no '__index'
local function raw (t) return rawget(t, "x") end
local function rawname (t) return rawget(t, "name") end
local s = 0
for i = 1, 300 do s = s + raw(objs[1]) + (rawname(objs[1]) == nil and 1 or 100) end
objs[1].name = "own"
for i = 1, 300 do s = s + raw(objs[i % 2 + 1]) + (rawname(objs[1]) == nil and 1 or 100) end
objs[1].x = nil
for i = 1, 300 do s = s + (raw(objs[i % 3 + 1]) or 7) end
print(s, pcall(raw, 1)); print(pcall(rawget, A))
-- of values of any type; t2.val.mtof: a '__metatable' comes and goes
local D = {name = "d"}
local ud = io.stdout
local vals = {objs[1], 1, "s", objs[4], 2.5, nil, ud, true, print, setmetatable({}, D)}
local function any (l, i) local m = getmetatable(l[i]); return m end
local function count (l, n)
  local a, d, none, other = 0, 0, 0, 0
  for i = 1, n do
    local x = l[i % 10 + 1]
    local m = getmetatable(x)
    if m == A then a = a + 1 elseif m ~= D then other = other + 1 else d = d + 1 end
    if getmetatable(x) == nil then none = none + 1 end
  end
  return a, d, none, other
end
print(count(vals, 1000))
D.__metatable = "locked"
print(count(vals, 1000))
D.__metatable = nil
debug.setmetatable(1, A)
print(count(vals, 1000))
debug.setmetatable(1, nil)
A.__metatable = D
print(count(vals, 1000))
A.__metatable = nil
print(count(vals, 1000), any(vals, 3) == getmetatable(""), any(vals, 7) == getmetatable(ud))

-- rawget in metamethods, of fields that are there, absent, or come later
local R = {}
R.__index = function (t, k) return rawget(t, "base") and k end
R.__le = function (a, b) return rawget(a, "n") <= rawget(b, "n") end
local function ordered (a, b, n)
  local r = 0
  for i = 1, n do
    if a <= b then r = r + 1 end
    if a.none == "none" then r = r + 1000 end
  end
  return r
end
local x, y = setmetatable({n = 1}, R), setmetatable({n = 2, base = true}, R)
print(ordered(x, y, 300), ordered(y, x, 300))
x.base = true; print(ordered(x, y, 300))
x.n = 2.5; print(ordered(x, y, 300)); x.n = nil; print(pcall(ordered, x, y, 300))
