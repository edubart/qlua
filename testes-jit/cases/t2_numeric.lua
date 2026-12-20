-- tier 2 (register-cached numeric loops): types, deopts, exits; run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local mi, ma = math.mininteger, math.maxinteger
local inf, nan = 1/0, 0/0

local function fmt(...)
  local t = table.pack(...)
  for i = 1, t.n do
    local x = t[i]
    if type(x) == "number" then
      if x ~= x then t[i] = "nan"
      elseif math.type(x) == "float" then
        t[i] = string.format("%.17g", x) .. (x == 0 and 1/x < 0 and "(-0)" or "") .. "f"
      else t[i] = tostring(x) end
    else t[i] = tostring(x) end
  end
  return table.concat(t, ",")
end

-- mandelbrot-like float kernel with an integer counter
local function mand(cr, ci, maxit)
  local zr, zi, zr2, zi2, it = 0.0, 0.0, 0.0, 0.0, 0
  while it < maxit and zr2 + zi2 <= 4.0 do
    zi = 2.0 * zr * zi + ci
    zr = zr2 - zi2 + cr
    zr2 = zr * zr
    zi2 = zi * zi
    it = it + 1
  end
  return it, zr, zi
end
case("t2.mand", function(k)
  return fmt(mand(-0.5, 0.25, 50), mand(0.3 + k / 100, 0.5, 30), mand(2, 2, 10))
end)

-- integer wraparound inside the loop
case("t2.wrap", function(k)
  local x, y = ma - 5, mi + 5
  for i = 1, 10 do x = x + 1; y = y - 1; end
  local m = 1
  for i = 1, 70 do m = m * 3 end
  return fmt(x, y, m, -mi, mi // 1)
end)

-- a loop-carried local changes type on some entries: the entry guard
-- must miss (int on early calls, float later), never miscompute
local function acc(start, n)
  local s = start
  local j = 0
  while j < n do s = s + j; j = j + 1 end
  return s
end
case("t2.typechange", function(k)
  return fmt(acc(k % 3 == 0 and 1.5 or 1, 20), acc(ma, 3), acc(-0.0, 1))
end)

-- variable changes type mid-loop (int -> float through '/')
case("t2.midtype", function(k)
  local x = 7
  local n = 0
  while n < 6 do
    if n == 3 then x = x / 2 else x = x + 1 end
    n = n + 1
  end
  return fmt(x)
end)

-- NaN, inf, -0.0 in compares and arithmetic
case("t2.nan", function(k)
  local a, b, c, n = 0.0, -0.0, nan, 0
  local lt, le, eq = 0, 0, 0
  for i = 1, 8 do
    if c < a then lt = lt + 1 end
    if not (c <= b) then le = le + 1 end
    if a == b then eq = eq + 1 end
    if c ~= c then n = n + 1 end
    a = a * -1.0
    b = b - 0.0
  end
  local z = -0.0
  for i = 1, 3 do z = z * 1.0 end
  local w = inf
  for i = 1, 3 do w = w - inf end
  return fmt(lt, le, eq, n, a, b, z, w)
end)

-- float compares with integer immediates; int/float at 2^53
case("t2.immcmp", function(k)
  local x, c = 0.5, 0
  while x < 100 do x = x * 2.0; c = c + 1 end
  local y, d = 9007199254740990.0, 0
  while y <= 9007199254740994 do y = y + 1.0; d = d + 1; if d > 10 then break end end
  local i, e = 2^53 - 3, 0
  repeat i = i + 1; e = e + 1 until e > 5
  local g = 0
  for q = 1, 10 do if q > 5 then g = g + q end; if q >= 9 then g = g + 100 end end
  return fmt(x, c, y, d, i, e, g)
end)

-- for loops: float steps, negative steps, overflowing limits
case("t2.forloops", function(k)
  local s1 = 0
  for i = 1, 3, 0.25 do s1 = s1 + i end
  local s2 = 0
  for i = 10, 1, -3 do s2 = s2 + i end
  local s3, c3 = 0, 0
  for i = ma - 3, ma do s3 = s3 ~ i; c3 = c3 + 1 end
  local s4, c4 = 0, 0
  for i = mi + 2, mi, -1 do s4 = s4 + 1; c4 = c4 + 1 end
  local s5 = 0
  for i = 1, 2.5 do s5 = s5 + i end
  local s6 = 0.0
  for i = 1.0, -1.0, -0.5 do s6 = s6 + i * i end
  local s7 = 0
  for i = 1, 0 do s7 = s7 + 1 end
  return fmt(s1, s2, s3, c3, s4, c4, s5, s6, s7)
end)

-- integer mod and idiv (constants, registers, negative, by zero)
case("t2.moddiv", function(k)
  local a, b = 0, 0
  for i = -7, 7 do a = a + i % 3 + i // 4; b = b + i % -3 + i // -4 end
  local c = 0
  for i = 1, 10 do c = c + 100 // i + 100 % i end
  local m = 0
  for i = 3, -3, -1 do m = m + 10 % (i == 0 and 1 or i) end
  return fmt(a, b, c, m)
end)
case("t2.div0", function(k)
  local s = 0
  for i = 3, -1, -1 do s = s + 10 // i end
  return s
end)
case("t2.mod0", function(k)
  local s = 0
  for i = 3, -1, -1 do s = s + 10 % i end
  return s
end)
case("t2.fdiv0", function(k)
  local s = 0.0
  for i = 3, -1, -1 do s = s + 10 / i end
  return fmt(s)
end)

-- break and goto out of the region; values must be written back
case("t2.break", function(k)
  local x, y, i = 0, 0.0, 0
  while true do
    x = x + 3; y = y + 0.5; i = i + 1
    if x > 20 + k % 5 then break end
  end
  local z = 0
  for j = 1, 100 do
    z = z + j
    if z > 50 then goto out end
  end
  z = -1
  ::out::
  return fmt(x, y, i, z)
end)

-- bitwise ops, unary minus, moves
case("t2.bits", function(k)
  local a, b, c = 0x1234, 0, 0
  for i = 1, 16 do
    b = b ~ (a & 0xff) | (i << 0)
    c = -c + i
    a = a ~ 0x55
    local t = a
    a = b
    b = t
  end
  return fmt(a, b, c)
end)

-- closures created after the loop see the written-back values
case("t2.upval", function(k)
  local x, y = 0, 0.0
  for i = 1, 10 do x = x + i; y = y + 0.5 end
  local f = function () return x, y end
  return fmt(f())
end)

-- debug.getlocal right after a loop sees the current values
case("t2.getlocal", function(k)
  local x, y = 1, 1.0
  local n = 0
  while n < 7 do x = x * 2; y = y * 3.0; n = n + 1 end
  local _, vx = debug.getlocal(1, 1)
  local _, vy = debug.getlocal(1, 2)
  return fmt(vx, vy, n)
end)

-- loops that are not regions (calls, tables, errors) still mix with them
case("t2.mixed", function(k)
  local t = {}
  local s = 0
  for i = 1, 10 do s = s + i; t[i] = s end
  local ok, e = pcall(function ()
    local v = 0
    for i = 1, 10 do v = v + i; if i == 5 then error("boom" .. v) end end
  end)
  local co = coroutine.wrap(function ()
    local a = 0
    for i = 1, 3 do a = a + i; coroutine.yield(a) end
    return -a
  end)
  return fmt(s, #t, t[10], ok, e, co(), co(), co(), co())
end)

-- hooks set while a region's function is running
case("t2.hook", function(k)
  local cnt = 0
  local x = 0
  for i = 1, 50 do
    x = x + i
    if i == 25 then debug.sethook(function () cnt = cnt + 1 end, "", 1) end
  end
  debug.sethook()
  local y = 0
  for i = 1, 50 do y = y + i end
  return fmt(x, y, cnt > 0)
end)

-- string operands: never cached, arithmetic coercion must still work
case("t2.strings", function(k)
  local s, n = "10", 0
  for i = 1, 5 do n = n + i end
  local m = 0
  for i = 1, 3 do m = m + s end
  return fmt(n, m)
end)

-- collectgarbage between region entries
case("t2.gc", function(k)
  local total = 0
  for r = 1, 5 do
    local x = 0.0
    for i = 1, 100 do x = x + i * 0.5 end
    total = total + x
    collectgarbage("step")
  end
  return fmt(total)
end)

-- arrays: typed loads/stores, holes, element type changes, metatables
case("t2.arrays", function(k)
  local a = {}
  for i = 1, 20 do a[i] = i * 2 end
  local s = 0
  for i = 1, 20 do s = s + a[i] end
  for i = 1, 20 do a[i] = a[i] + 0.5 end          -- int -> float elements
  local f = 0.0
  for i = 1, 20 do f = f + a[i] end
  a[7] = "x"                                       -- string element mid-array
  local ok, e = pcall(function ()
    local t = 0
    for i = 1, 20 do t = t + a[i] end
    return t
  end)
  a[7] = nil                                       -- hole
  local cnt = 0
  for i = 1, 20 do if a[i] then cnt = cnt + 1 end end
  local b = {true, false, true}
  local nb = 0
  for i = 1, 3 do if not b[i] then nb = nb + 1 end; b[i] = i end
  local swaps = {5, 4, 3, 2, 1}
  local i, j = 1, 5
  while i < j do swaps[i], swaps[j] = swaps[j], swaps[i]; i = i + 1; j = j - 1 end
  return fmt(s, f, ok, e, cnt, nb, b[1], b[3], table.concat(swaps, ":"))
end)

case("t2.arrmeta", function(k)
  local log = 0
  local t = setmetatable({1, 2, 3}, {
    __index = function (t, i) log = log + 1; return i * 10 end,
    __newindex = function (t, i, v) log = log + 100; rawset(t, i, v) end})
  local s = 0
  for i = 1, 6 do s = s + t[i] end                  -- 4..6 through __index
  for i = 1, 6 do t[i] = i end                      -- 4..6 through __newindex
  local g = {}
  for i = 1, 10 do g[i] = i * i end                 -- growing table
  local n = 0
  for i = 1, 10 do n = n + g[i] end
  local u = 1.5
  local function up() local acc = 0.0; for i = 1, 4 do acc = acc + u * i end; return acc end
  local r1 = up(); u = 2; local r2 = up()            -- upvalue changes type
  local tt = {1, 2, 3}
  local w = 0
  local ok, e = pcall(function ()
    for i = 1, 3 do w = w + tt[i]; if i == 2 then tt = 5 end end
  end)
  return fmt(s, log, n, r1, r2, ok, e, w)
end)

-- a dead temporary that is int on one path and float on another
case("t2.deadtemp", function(k)
  local s = 0.0
  for i = 1, 10 do
    local t
    if i % 2 == 0 then t = i * 2 else t = i * 0.5 end
    s = s + t
  end
  return fmt(s)
end)
