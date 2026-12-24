-- numbers that are sometimes integers, sometimes floats, in fields and items: what is
-- loaded as a float (the next instruction adds a float to it), what must stay an
-- integer, and the stores that change the type
local function show(...) print(...) end

-- the sum has the type of stock Lua, also for integers a float cannot hold
local big = math.maxinteger
local function fields(t, n, x)
  for i = 1, n do
    local o = t[i]
    o.sum = o.sum + x
    o.sum = x * o.sum
    o.n = o.n - 0.5
    o.last = o.sum
  end
end
local objs = {}
for r = 1, 60 do
  for i = 1, 12 do
    local o = objs[i] or {}
    objs[i] = o
    if (r + i) % 3 ~= 0 then o.sum = i; o.n = big - i else o.sum = i + 0.25; o.n = i / 8 end
    o.last = o.last or 0
  end
  fields(objs, #objs, r % 5 + 0.5)
end
for i = 1, 12 do show(objs[i].sum, objs[i].n, objs[i].last) end

-- items; an integer sum stays one
local function items(a, b, n, x)
  local s = 0
  for i = 1, n do
    a[i] = a[i] + x
    b[i] = b[i] * 2
    s = s + b[i]
  end
  return s
end
for r = 1, 60 do
  local a, b = {}, {}
  for i = 1, 20 do
    a[i] = (i + r) % 2 == 0 and i or i + 0.5
    b[i] = (r % 7 == 0 and i == 11) and 1.0 or i
  end
  local s = items(a, b, 20, 0.25)
  if r % 7 < 2 then show(s, math.type(s), a[3], a[4], b[11], b[12]) end
end

-- rows of a grid with both kinds: 't[i][j]' has its row in a register
local function grid(g, n)
  local d = 0
  for i = 1, n do
    for j = 1, n do
      if g[i][j] + g[j][i] < g[i][n] then d = d + g[i][j] else d = d + 1 end
      g[i][j] = g[i][j] + 0
    end
  end
  return d
end
for r = 1, 40 do
  local g = {}
  for i = 1, 9 do
    g[i] = {}
    for j = 1, 9 do g[i][j] = (i * j + r) % 4 == 0 and i + j + 0.0 or (i * j) % 5 == 0 and math.huge or i + j end
  end
  local d = grid(g, 9)
  if r % 8 == 0 then show(d, g[2][3], g[4][4], math.type(g[2][2])) end
end

-- what is neither: nil past the end of the array, no number, '__index', '__newindex'
local function past(a, k, n, x)
  local s = 0
  for i = 1, n do
    local v = a[k[i]]
    v = v + x
    s = s + v
  end
  return s
end
local arr = {1, 2.5, 3, 4.5, 5, 6.5, 7, 8.5}
local low, high = {1, 2, 3, 4, 5, 6, 7, 8}, {1, 2, 3, 4, 5, 6, 7, 1 << 40}
for r = 1, 200 do past(arr, low, 8, 0.5) end
show(past(arr, low, 8, 0.5))
show(pcall(past, arr, high, 8, 0.5))
show(past(setmetatable({1, 2.5, 3, 4.5, 5, 6.5, 7}, {__index = function (_, k) return k * 100 end}), low, 8, 0.5))
arr[4] = "10"
show(past(arr, low, 8, 0.5))
arr[4] = setmetatable({}, {__add = function (_, y) return y * 1000 end})
show(past(arr, low, 8, 0.5))
arr[4] = false
show(pcall(past, arr, low, 8, 0.5))

local function acc(o, n, x)
  for i = 1, n do o.v = o.v + x end
  return o.v
end
for r = 1, 200 do acc({v = r % 2 == 0 and 1 or 1.5, w = 1, z = r}, 6, 0.5) end
show(acc({v = 1, w = 1, z = 1}, 6, 0.5), acc({v = 1.5, w = 1, z = 1}, 6, 0.5))
show(pcall(acc, {w = 1, z = 1, q = 1}, 6, 0.5))
show(pcall(acc, {v = true, w = 1, z = 1}, 6, 0.5))
show(acc({v = "7", w = 1, z = 1}, 6, 0.5))
local log = {}
local p = setmetatable({w = 1, z = 1, q = 1}, {
  __index = function (t, k) return 40 end,
  __newindex = function (t, k, v) log[#log + 1] = k .. v end})
show(acc(p, 3, 0.5), table.concat(log, " "), rawget(p, "v"))

-- the other operand is a float now and then only
local function maybe(o, k, n)
  local x = k[1]
  for i = 1, n do o.v = o.v + x; x = k[i % 3 + 1] end
  return o.v
end
for r = 1, 200 do
  local v = maybe({v = r % 2 == 0 and 1 or 1.5, w = 1}, {0.5, 0.25, 1.0}, 9)
  if r > 198 then show(v) end
end
local v = maybe({v = 1, w = 1}, {1, 2, 3}, 9)
show(v, math.type(v))

-- string keys of a table that comes late: no integers
local names, count = {"a", "b", "c", "d"}, {a = 0, b = 0, c = 0, d = 0.0}
local function pick(i) return {name = {names[i % 4 + 1]}} end
for i = 1, 400 do
  local o = pick(i)
  count[o.name[1]] = count[o.name[1]] + 1
end
show(count.a, count.b, count.c, count.d)
