-- tier 2: 'math.floor(x / y)' of two integers is one division, without floats
-- (fusediv, ljit_r_tr.c).  The result has to be that of the rounded quotient:
-- around 2^53 and beyond, for divisors that are negative, 0 or large, and for
-- what is no integer in the end.  Every value is printed; run by run.sh
local harness = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local out                      -- the lines of a case: its result
local function print (...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = tostring(t[i]) end
  out[#out + 1] = table.concat(t, "\t")
end
local function case (name, f)
  harness(name, function() out = {}; f(); return table.concat(out, "\n") end)
end

local floor = math.floor
local function S(v)
  return (tostring(v):gsub("%-nan", "nan")) .. ":" .. tostring(math.type(v))
end

local maxi, mini = math.maxinteger, math.mininteger
local P53 = 1 << 53
local xs = {0, 1, -1, 2, -2, 6, 7, -6, -7, -8, 99, 100, -100, -101, 1 << 31,
  (1 << 32) - 1, 1 << 32, -(1 << 32), 10^15 // 1 | 0, -(10^15 // 1 | 0),
  P53 - 1, P53, P53 + 1, -P53, -P53 - 1, -P53 + 1, (1 << 54) - 1,
  (1 << 62) + 1, maxi, maxi - 1, mini, mini + 1}
local ys = {1, 2, 3, 7, 10, 1 << 31, (1 << 32) + 1, P53 - 1, P53, P53 + 1,
  maxi, 0, -1, -2, -7, mini}

-- each pair many times, in a loop of its own and as the usual case
local function var (x, y, n)
  local r, sum = 0, 0
  for i = 1, n do r = floor(x / y); sum = sum + i end
  return r, sum
end
local function lib (x, y, n)
  local r
  for i = 1, n do r = math.floor((x + i - i) / (y + i - i)) end
  return r
end
case("t2_divfloor pairs", function()
  for _, x in ipairs(xs) do
    local t = {}
    for _, y in ipairs(ys) do
      t[#t + 1] = S((var(x, y, 40)))
      t[#t + 1] = S(lib(x, y, 3))
    end
    print(x, table.concat(t, " "))
  end
end)

-- the version for small ones meets the others
local function sweep (xs, y, out)
  for i = 1, #xs do out[i] = floor(xs[i] / y) end
end
case("t2_divfloor sweep", function()
  local out, r = {}, {}
  for k = 1, 60 do sweep(xs, 3, out) end
  for _, y in ipairs(ys) do
    if y ~= 0 then
      for k = 1, 4 do sweep(xs, y, out) end
      for i = 1, #xs do r[i] = S(out[i]) end
      print(table.concat(r, " "))
    end
  end
end)

-- constants: powers of 2, others, large ones
local function consts (x, n)
  local a, b, c, d, e, f, g, h
  for i = 1, n do
    a = floor(x / 1); b = floor(x / 2); c = floor(x / 3); d = floor(x / 146097)
    e = floor(x / 1024); f = floor(x / 9007199254740992)
    g = floor(x / 9007199254740991); h = floor(x / 9007199254740993)
  end
  return a, b, c, d, e, f, g, h
end
local function consts2 (x, n)
  local a, b, c, d
  for i = 1, n do
    a = floor(x / -3); b = floor(x / 0); c = floor(x / 2.0); d = floor(10 / 4)
  end
  return a, b, c, d
end
case("t2_divfloor constants", function()
  for _, x in ipairs(xs) do
    local t = table.pack(consts(x, 40))
    for i = 1, t.n do t[i] = S(t[i]) end
    print(x, table.concat(t, " "))
    if x ~= 0 then
      t = table.pack(consts2(x, 40))
      for i = 1, t.n do t[i] = S(t[i]) end
      print(x, table.concat(t, " "))
    end
  end
end)

-- as a tail call of an inlined function, in an expression, as an argument
local function div (a, b) return math.floor(a / b) end
local function date (jdn)
  local a = jdn + 32044
  local b = div(4 * a + 3, 146097)
  local c = a - div(146097 * b, 4)
  local d = div(4 * c + 3, 1461)
  local e = c - div(1461 * d, 4)
  local m = div(5 * e + 2, 153)
  return 100 * b + d - 4800 + div(m, 10), m + 3 - 12 * div(m, 10),
    e - div(153 * m + 2, 5) + 1
end
case("t2_divfloor inlined", function()
  for j = 2451545, 2452545, 7 do print(date(j)) end
  local s = 0
  for i = 1, 300 do
    s = s + math.max(floor(i / 7), floor(-i / 7)) + floor(floor(i / 2) / 3)
  end
  print(s)
end)

-- a jump to the call; a value of another type; floor replaced meanwhile
local function either (x, y, c, n)
  local r = 0
  for i = 1, n do r = r + floor(c and x / y or 2.5) + floor(c or x / y) end
  return r
end
case("t2_divfloor jump", function()
  print(either(7, 2, false, 100)); print(either(7, 2, 3.25, 100))
  print(either(7, 2, false, 100))
end)
case("t2_divfloor types", function()
  local function f (x, y, n)
    local r = 0
    for i = 1, n do r = floor(x / y) end
    return r
  end
  for _, p in ipairs{{7, 2}, {7.5, 2}, {7, 2.5}, {"7", 2}, {7, 2}, {-7, 2}} do
    print(S(f(p[1], p[2], 200)))
  end
  print(pcall(f, {}, 2, 5)); print(pcall(f, 1, nil, 5))
end)
case("t2_divfloor replaced", function()
  local old, fl = math.floor, math.floor
  local function f (x, y, n)
    local r = 0
    for i = 1, n do r = r + math.floor(x / y) + fl(x / y) end
    return r
  end
  print(f(7, 2, 200))
  math.floor = function(v) return v end
  print(f(7, 2, 200))
  fl = function(v) return -v end
  print(f(7, 2, 200))
  math.floor = old; fl = old
  print(f(7, 2, 200))
end)

-- the dead slots of the call hold no object: it is collected as in stock Lua
case("t2_divfloor dead slots", function()
  local weak = setmetatable({}, {__mode = "v"})
  local function f (x, n)
    local r = 0
    for i = 1, n do
      do local a, b, c = {}, {}, {}; weak[1] = a; weak[2] = b; weak[3] = c end
      r = r + floor(x / i)
      collectgarbage()
      print(weak[1] == nil, weak[2] == nil, weak[3] == nil)
    end
    return r
  end
  print(f(1000, 40))
end)
