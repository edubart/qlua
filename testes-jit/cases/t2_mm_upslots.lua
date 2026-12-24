-- Metamethods whose upvalues are locals of the function with the loop: classes
-- kept in a local, state that they set.  In the middle of one of them, its
-- upvalue becomes another variable (debug.upvaluejoin), or the class another
-- table.
local setmetatable, print = setmetatable, print

local V = {} V.__index = V
local calls, last, scale = 0, nil, 1
V.__add = function (a, b)
  calls = calls + 1
  return setmetatable({x = a.x + b.x, y = a.y + b.y}, V)
end
V.__sub = function (a, b)  -- (a second operand)
  if a == 0 then last = b; return setmetatable({x = -b.x, y = -b.y}, V) end
  return setmetatable({x = a.x - b.x, y = a.y - b.y}, V)
end
V.__mul = function (a, b) return setmetatable({x = a.x * b * scale, y = a.y * b}, V) end
V.__unm = function (a) return setmetatable({x = -a.x, y = a.y}, V) end
local function new (x, y) return setmetatable({x = x, y = y}, V) end

-- operators, and the class another table later
local s = new(0, 0)
for i = 1, 600 do
  local p = new(i, i % 7)
  s = s + p * 2 + (0 - p) + -p
  if i == 300 then
    print(getmetatable(s) == V, s.x, s.y, calls, last.x)
    scale = 0.5
  elseif i == 450 then
    local W = {} for k, v in pairs(V) do W[k] = v end
    W.__index = W; V = W
  end
  if i % 100 == 0 then print(i, getmetatable(s) == V, s.x, s.y) end
end
print(s.x, s.y, calls, last.x)

-- '__index' and '__newindex'
local base, log, hits = {a = 1, b = 2.5}, {}, 0
local o = setmetatable({}, {
  __index = function (t, k) hits = hits + 1; return base[k] end,
  __newindex = function (t, k, v) hits = hits + 2; log[k] = v end})
local n = 0
for i = 1, 600 do
  n = n + o.a + o.b
  o.c = i
  o.d = 7
  if i == 300 then base = {a = 10, b = "3"} end
  if i == 400 then log = {} end
  if i == 500 then hits = 0.5 end
end
print(n, hits, log.c, log.d)

-- another variable as the upvalue: before the loop's turn, and in the function
local function other () local a2, b2 = 100, {k = 5}
  return function () return a2, b2 end end
for kind = 1, 4 do
  local a, b, armed, f = 1, {k = 2}, false, nil
  local g = other()
  local function swap ()
    for j = 1, 9 do
      local name = debug.getupvalue(f, j)
      if name == "a" then debug.upvaluejoin(f, j, g, 1)
      elseif name == "b" then debug.upvaluejoin(f, j, g, 2) end
    end
  end
  local w = setmetatable({}, {__index = coroutine.wrap(function ()
    while true do
      if armed then armed = false; swap() end
      coroutine.yield(1)
    end
  end)})
  f = function (x, y)
    local u = a + b.k
    if kind % 2 == 0 then u = u + w.foo end
    a = a + 1
    return u + a + b.k
  end
  local m = setmetatable({}, {__add = f, __index = f, __unm = f})
  local r = 0
  for i = 1, 600 do
    if i == 300 then armed = true end
    if i == 300 and kind % 2 == 1 then swap() end
    if kind <= 2 then r = r + (m + i) else r = r + m.zz end
    if i % 100 == 0 then print(kind, i, r, a) end
  end
  print(kind, r, a, (g()), select(2, g()).k)
end

-- an error in one of them, and what the debugger sees there
local depth, limit = 0, 500
local E = setmetatable({}, {__add = function (a, i)
  depth = depth + 1
  if i == limit then
    local name, v = debug.getupvalue(debug.getinfo(1, "f").func, 1)
    error(name .. v, 0)
  end
  return depth
end})
print(select(2, pcall(function ()
  local d, lim = 0, 500
  local F = setmetatable({}, {__add = function (a, i)
    d = d + 1
    if i == lim then d = d + 1000; error("at " .. d, 0) end
    return d
  end})
  local r = 0
  for i = 1, 600 do r = r + (F + i) end
end)))
local r = 0
for i = 1, 499 do r = r + (E + i) end
print(r, depth, pcall(function () return E + 500 end))
