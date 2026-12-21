-- Written for the M9 observed-type hints (removed in M18; the shapes stay
-- as a test).  Then: a prototype was compiled from a live frame, and
-- the tags found there (parameters, stale slots, upvalues, fields and
-- array elements of tables reachable from parameters and upvalues) pick
-- int-first or float-first stencil layouts.  Here every function warms up
-- with one type and is then fed the others (floats, strings, NaN, -0.0,
-- metamethods, nil), so a stale guess must still give the same results.
-- Also GETUPVAL/SETUPVAL at several upvalue indices (hole UVB).  Run by
-- diff.sh.
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local mt = setmetatable({}, {
  __add = function () return "mm+" end, __sub = function () return "mm-" end,
  __lt = function (a, b) return type(a) == "table" end,
  __le = function (a, b) return type(b) == "table" end,
  __index = function (t, k) return 7 end })
local nan = 0/0
local vals = { 3, 2.5, -0.0, nan, "7", "0x10", math.mininteger,
               math.maxinteger, 4.0, mt }

local function p (r, f, ...)
  local res = table.pack(pcall(f, ...))
  for i = 1, res.n do res[i] = tostring(res[i]) end
  r[#r + 1] = table.concat(res, ",", 1, res.n)
end

-- parameters: warmed with integers
local function par (a, b)
  local s = a + b
  local d = a - b
  local m = a * 3
  local c = (a < b) and 1 or 0
  local e = (a <= 2) and 1 or 0
  return s, d, m, c, e
end

-- upvalues at indices 0..4, warmed with integers then floats
local u0, u1, u2, u3, u4 = 1, 2, 3, 4, 5
local function upv (x)
  local r = u0 + u1 * u2 - u3 + u4 + x
  u4 = u4 + 1; u3 = u3; u0 = x
  return r, (u2 < x) and 1 or 0, u4
end

-- table elements and fields: warmed with integers
local arr = {}
for i = 1, 100 do arr[i] = i end
local obj = { f = 1, g = 2.5, sub = { h = 3 } }
local function tab (t, o, i)
  local v = t[i] + t[i + 1]
  local w = (t[i] < t[i + 1]) and 1 or 0
  local f = o.f + o.g
  local h = o.sub.h * 2
  return v, w, f, h, t[2] - 1
end

case("par_int", function (it)
  local r = {}
  for _ = 1, 50 do par(_, 3) end
  for _, x in ipairs(vals) do
    for _, y in ipairs(vals) do p(r, par, x, y) end
  end
  return table.concat(r, " ")
end)

case("upv", function (it)
  local r = {}
  u0, u1, u2, u3, u4 = 1, 2, 3, 4, 5
  for k = 1, 50 do upv(k) end
  for _, x in ipairs(vals) do
    u1 = x; p(r, upv, 1); u1 = 2
    u2 = x; p(r, upv, 2.5); u2 = 3
    p(r, upv, x)
  end
  return table.concat(r, " ")
end)

case("tab", function (it)
  local r = {}
  for k = 1, 50 do tab(arr, obj, k) end
  local fa = {}
  for i = 1, 100 do fa[i] = i + 0.5 end
  p(r, tab, fa, obj, 3)
  p(r, tab, arr, { f = 2.5, g = 1, sub = { h = 0.5 } }, 4)
  p(r, tab, { "1", "2", "3", nan }, { f = "1", g = "2", sub = { h = "4" } }, 1)
  p(r, tab, { mt, mt, mt }, { f = mt, g = 1, sub = mt }, 1)
  p(r, tab, setmetatable({}, getmetatable(mt)), obj, 1)
  p(r, tab, {}, obj, 1)
  p(r, tab, arr, {}, 1)
  arr[50] = 2.5; arr[25] = "x"
  p(r, tab, arr, obj, 49)
  p(r, tab, arr, obj, 24)
  arr[50] = 50; arr[25] = 25
  return table.concat(r, " ")
end)

-- a loop compiled at its back-edge with float locals, then fed ints
local function osr (n, x)
  local acc, y = 0.5, x
  for i = 1, n do
    acc = acc + y * i
    y = y - 1
    if acc < y then acc = acc + 1 end
  end
  return acc, y
end
case("osr", function (it)
  local r = {}
  p(r, osr, 300, 1.5)
  p(r, osr, 3, 2)
  p(r, osr, 3, "2")
  p(r, osr, 3, math.maxinteger)
  p(r, osr, 3, mt)
  return table.concat(r, " ")
end)
