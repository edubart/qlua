-- The math builtins of ljit_s_intr.c (math.floor, ceil, abs, sqrt,
-- tointeger, type, sin, cos, tan, asin, acos, atan, exp, log with one
-- argument; min, max, fmod, ult with two): every result with its subtype
-- for every argument class, through every kind of call site (local,
-- upvalue, field of 'math', field of another table, a global alias),
-- with the results adjusted to 0, 1 and several values, as the last
-- argument of another call, inside a vararg function, with the callee
-- replaced at run time, and under a count hook.  Errors print their
-- message (the library's, raised from the C function).
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local mi, ma = math.mininteger, math.maxinteger
local VALS = {0, -0.0, 1, -1, 3, -3, 7, -7, 2.5, -2.5, 0.5, -0.5, 1.5, -1.5,
  1e300, -1e300, 0/0, -(0/0), 1/0, -1/0, ma, mi, ma - 1, mi + 1, 2^63, -2^63,
  2^63 - 1024, -2^63 + 1024, 2^53, 2^53 + 2, -2^53 - 2, 2^64, -2^64,
  4503599627370495.5, -4503599627370495.5, 1e-310, -1e-310, 0.75, -0.75,
  "4", "-2.5", "0x10", " 3 ", "x", "", false, true, {}, print}
local function show (x)
  local t = math.type(x)
  if t == "float" then return string.format("%a", x) end
  if t == "integer" then return "i" .. tostring(x) end
  if type(x) == "string" then return "s:" .. x end
  return tostring(type(x) == "table" and "table" or
                  type(x) == "function" and "function" or x)
end
local function showall (...)
  local t = {select("#", ...)}
  for i = 1, select("#", ...) do t[#t + 1] = show((select(i, ...))) end
  return table.concat(t, ",")
end
local function err (msg)  -- error messages without addresses
  return (tostring(msg):gsub("0x%x+", "ADDR"))
end
local ONE = {"floor", "ceil", "abs", "sqrt", "tointeger", "type", "sin",
  "cos", "tan", "asin", "acos", "atan", "exp", "log"}
local TWO = {"min", "max", "fmod", "ult"}
local PAIRS = {{3, 5}, {5, 3}, {-3, 5}, {3, -5}, {mi, -1}, {mi, 1}, {ma, -1},
  {7, 0}, {-7, 0}, {0, 0}, {7, -1}, {-7, -1}, {7, 2}, {-7, 2}, {7, -2},
  {-7, -2}, {2.5, 1}, {1, 2.5}, {3, 3.0}, {3.0, 3}, {-0.0, 0}, {0, -0.0},
  {-0.0, 0.0}, {0.0, -0.0}, {0/0, 1}, {1, 0/0}, {0/0, 0/0}, {1/0, -1/0},
  {5.5, 2}, {-5.5, 2}, {5.5, -2}, {5, 0.0}, {5.0, 0}, {1e300, 1e-300},
  {2^53, 2^53 + 1}, {2^53 + 1, 2^53}, {ma, 2^63}, {2^63, ma}, {mi, -2^63},
  {-2^63, mi}, {ma, ma + 0.0}, {1, 2^63}, {-1, mi}, {mi, ma},
  {"10", 9}, {9, "10"}, {"a", "b"}, {"b", "a"}, {"3", "4"}, {{}, 1},
  {1, {}}, {nil, 1}, {1, nil}, {true, 1}, {1.0, 2}, {-1.0, 2}}

-- one site per function and kind: 'kind' is how the callee is reached
local KINDS = {
  field = "return function (x, y) local r = math.%s(%s) return r end",
  upval = "local %s = math.%s return function (x, y) local r = %s(%s) return r end",
  loc = "return function (x, y) local %s = math.%s local r = %s(%s) return r end",
  other = "local M = {%s = math.%s} return function (x, y) local r = M.%s(%s) return r end",
  alias = "ALIAS_%s = math.%s return function (x, y) local r = ALIAS_%s(%s) return r end",
}
local KORDER = {"field", "upval", "loc", "other", "alias"}
local function site (kind, name, args)
  local src = KINDS[kind]
  if kind == "field" then src = src:format(name, args)
  else src = src:format(name, name, name, args) end
  return assert(load(src))()
end
for _, kind in ipairs(KORDER) do
  for _, name in ipairs(ONE) do
    local f = site(kind, name, "x")
    case(("math.%s.%s"):format(kind, name), function ()
      local t = {}
      for i = 1, #VALS do
        local ok, r = pcall(f, VALS[i])
        t[#t + 1] = ok and show(r) or "E:" .. err(r)
      end
      return table.concat(t, " ")
    end)
  end
  for _, name in ipairs(TWO) do
    local f = site(kind, name, "x, y")
    case(("math.%s.%s"):format(kind, name), function ()
      local t = {}
      for i = 1, #PAIRS do
        local ok, r = pcall(f, PAIRS[i][1], PAIRS[i][2])
        t[#t + 1] = ok and show(r) or "E:" .. err(r)
      end
      return table.concat(t, " ")
    end)
  end
end

-- missing and extra arguments (other arities: the real call)
case("math.arity", function ()
  local t = {}
  local function p (...) t[#t + 1] = select(1, pcall(...)) and showall(select(2, pcall(...)))
                                      or "E:" .. err(select(2, pcall(...))) end
  p(function () local r = math.floor() return r end)
  p(function () local r = math.floor(2.5, 1) return r end)
  p(function () local r = math.sin() return r end)
  p(function () local r = math.atan(1, 2) return r end)
  p(function () local r = math.atan(1, -2) return r end)
  p(function () local r = math.log(8, 2) return r end)
  p(function () local r = math.log(100, 10) return r end)
  p(function () local r = math.log(27, 3) return r end)
  p(function () local r = math.min(3) return r end)
  p(function () local r = math.min() return r end)
  p(function () local r = math.max(1, 5, 3) return r end)
  p(function () local r = math.min(4, 2, 3.5) return r end)
  p(function () local r = math.fmod(5) return r end)
  p(function () local r = math.ult(1) return r end)
  p(function () local r = math.type() return r end)
  p(function () local r = math.tointeger() return r end)
  p(function () local r = math.type(nil) return r end)
  p(function () local r = math.tointeger(nil) return r end)
  return table.concat(t, " ")
end)

-- results adjusted to 0, 1, several and all values; as the last
-- argument of another call; in a vararg function; as a tail call
case("math.adjust", function (it)
  local x = it * 0.5 - 7
  math.floor(x)  -- no result
  local a = math.floor(x)
  local b, c, d = math.ceil(x), math.abs(x)
  local e, f, g = math.min(x, 3)
  local p1 = table.pack(math.max(x, -2))
  local p2 = table.pack(math.sqrt(it), math.type(x))
  local s = string.format("%s %s", math.floor(x), math.tointeger(x))
  local function va (...)
    local n = select("#", ...)
    local u = math.fmod(...)
    return n, u, math.ult(...), table.pack(math.min(...)).n
  end
  local function tail (y) return math.exp(y) end
  return showall(a, b, c, d, e, f, g, p1.n, p1[1], p2.n, p2[1], p2[2], s,
                 va(it, 3), va(it, 3.5), tail(x / 8))
end)

-- the callee changes at a site: other C functions, a Lua function,
-- math.floor replaced in the table and put back
case("math.replace", function (it)
  local fs = {math.floor, math.ceil, math.sin, function (v) return v * 2 end,
              math.abs, math.tointeger, math.type, math.exp, tostring}
  local t = {}
  for i = 1, #fs do
    local floor = fs[i]
    local r = floor(-2.5 + it % 3)
    t[#t + 1] = show(r)
  end
  local saved = math.floor
  if it % 2 == 0 then math.floor = math.ceil end
  t[#t + 1] = show(math.floor(2.5))
  math.floor = saved
  local min = math.max
  t[#t + 1] = show(min(1, 2))
  local ult = math.fmod
  t[#t + 1] = show(ult(7, 3))
  return table.concat(t, " ")
end)

-- a count hook (compiled code does not run; the same results)
case("math.hook", function (it)
  local n = 0
  debug.sethook(function () n = n + 1 end, "", 1)
  local s = 0
  for i = 1, 20 do
    s = s + math.floor(i / 3) + math.sin(i) + math.min(i, 7) + math.fmod(i, 4)
  end
  debug.sethook()
  return n > 0, s
end)

-- call hooks see every call
case("math.callhook", function (it)
  local n = 0
  local fl, mn, ty = math.floor, math.min, math.type
  debug.sethook(function ()
    local f = debug.getinfo(2, "f").func
    if f == fl or f == mn or f == ty then n = n + 1 end
  end, "c")
  local s = 0
  for i = 1, 10 do s = s + fl(i / 3) + mn(i, 4) + #ty(i) end
  debug.sethook()
  return n, s
end)

-- in a loop (tier 2 rejects loops with these calls; tier 1 runs them)
case("math.loop", function (it)
  local s, g, n = 0, 0.0, 0
  local floor, ceil, min, max, fmod = math.floor, math.ceil, math.min, math.max, math.fmod
  for i = -40, 40 do
    s = s + floor(i / 7) + ceil(i / 7) + min(i, 3) + max(i, -3) + fmod(i, 5)
    g = g + math.sin(i) + math.cos(i) + math.atan(i) + math.exp(i / 40) +
        math.log(i + 41) + math.sqrt(i + 40)
    if math.ult(i, 5) then n = n + 1 end
    if math.type(i / 2) == "float" then n = n + 1 end
    n = n + (math.tointeger(i / 2) or 0)
  end
  return showall(s, g, n)
end)

-- every builtin's name bound to another C function of the same arity:
-- the identity guard sends it to the real call
case("math.ident", function (it)
  local t = {}
  for _, name in ipairs(ONE) do
    local f = assert(load(("local %s = ... return function (x) local r = %s(x) return r end")
                          :format(name, name)))(math.deg)
    t[#t + 1] = show(f(2 + it % 2))
  end
  for _, name in ipairs(TWO) do
    local f = assert(load(("local %s = ... return function (x, y) local r = %s(x, y) return r end")
                          :format(name, name)))(math.ldexp)
    t[#t + 1] = show(f(7, 2 + it % 2))
  end
  return table.concat(t, " ")
end)
