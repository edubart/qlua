-- Written for the M6 compare/arith variants chosen by static type hints
-- (removed in M18; the shapes stay as a test)
-- (LOADF/LOADI/constants make a register "likely float/int"), then fed
-- values of the other types: ints where floats were guessed, floats where
-- ints were guessed, strings, NaN, -0.0, metamethods; forward and backward
-- (repeat-until) compare jumps.  Run by diff.sh.
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local mt = setmetatable({}, {
  __add = function () return "mm+" end, __sub = function () return "mm-" end,
  __mul = function () return "mm*" end, __mod = function () return "mm%" end,
  __idiv = function () return "mm//" end,
  __lt = function (a, b) return type(a) == "table" end,
  __le = function (a, b) return type(b) == "table" end,
  __eq = function () return true end })
local nan = 0/0
local vals = { 3, 2.5, -0.0, nan, "7", "0x10", 1e308, math.mininteger,
               math.maxinteger, 4.0, 4, mt }

local function p (r, f, ...)
  local res = table.pack(pcall(f, ...))
  for i = 1, res.n do res[i] = tostring(res[i]) end
  r[#r + 1] = table.concat(res, ",", 1, res.n)
end

-- float-hinted: zr, zi are floats (LOADF) before the loop, so in the
-- body ADD/MUL/LE are __f; the second iteration feeds them a and b
local function fl (a, b)
  local zr, zi = 0.0, 0.5
  local acc = 0.0
  local s, m, d, q, w, k, c1, c2, c3, c4, c5, c6
  for it = 1, 2 do
    s = zr + zi
    m = zr * zi
    d = zr - zi
    q = zr % zi
    w = zr // zi
    k = zr * 2.5 + 0.25
    c1 = (zr < zi) and 1 or 0
    c2 = (zr <= 4.0) and 1 or 0
    c3 = (zr == zi) and 1 or 0
    c4 = (zr >= 4.0) and 1 or 0
    c5 = (zr > -1.0) and 1 or 0
    c6 = (zr ~= 4.0) and 1 or 0
    local n = 0
    repeat acc = acc + 1.0; n = n + 1 until acc >= zi or n > 3
    zr = a; zi = b
  end
  return s, m, d, q, w, k, c1, c2, c3, c4, c5, c6, acc
end

-- int-hinted: i, j are integers (LOADI) before the loop, so in the body
-- ADD/ADDI/LT/EQI are __i; the second iteration feeds them a and b
local function il (a, b)
  local i, j = 0, 1
  local s, m, d, q, w, k, k2, k3, c1, c2, c3, c4, c5, n
  for it = 1, 2 do
    s = i + j
    m = i * j
    d = i - j
    q = i % j
    w = i // j
    k = i + 1
    k2 = i * 3
    k3 = i - 100000
    c1 = (i < j) and 1 or 0
    c2 = (i <= 4) and 1 or 0
    c3 = (i == j) and 1 or 0
    c4 = (i == 4) and 1 or 0
    c5 = (i > 2) and 1 or 0
    n = 0
    repeat n = n + 1 until n >= 3 or i == 4
    i = a; j = b
  end
  return s, m, d, q, w, k, k2, k3, c1, c2, c3, c4, c5, n
end

-- mixed hints: one float, one int (ADD__fw), float K with an int register
local function mx (a, b)
  local x, y = 1.5, 2
  local s, t, u, v
  for it = 1, 2 do
    s = x + y
    t = y * x
    u = y * 0.5
    v = (x < y) and 1 or 0
    x = a; y = b
  end
  return s, t, u, v
end

case("arith.hints", function (it)
  local r = {}
  for a = 1, #vals do
    for b = 1, #vals do
      p(r, fl, vals[a], vals[b])
      p(r, il, vals[a], vals[b])
      p(r, mx, vals[a], vals[b])
    end
  end
  return #r, table.concat(r, " ")
end)

-- a hot float loop like mandelbrot's whose guards flip to integers
case("arith.hints.loop", function (it)
  local total = 0
  for y = 0, 7 do
    local ci = (y % 2 == 0) and y * 0.25 - 1.0 or y - 1
    for x = 0, 7 do
      local cr = (x % 3 == 0) and x - 2 or x * 0.25 - 1.5
      local zr, zi, zr2, zi2 = 0.0, 0.0, 0.0, 0.0
      local iter = 0
      while iter < 20 and zr2 + zi2 <= 4.0 do
        zi = 2.0 * zr * zi + ci
        zr = zr2 - zi2 + cr
        zr2 = zr * zr
        zi2 = zi * zi
        iter = iter + 1
      end
      total = total + iter
    end
  end
  return total
end)
