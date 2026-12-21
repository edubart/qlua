-- math.floor/sqrt/abs called under a name that is not their own (a local
-- 'f', an upvalue 'mfloor', a field 't.fl', a parameter, a global): the
-- call site has no builtin's name, so it gets CALL__intr1 (ljit_s_call.c),
-- which recognizes the three functions by identity at run time and takes
-- the plain call for anything else (Lua functions, other C functions,
-- non-number arguments).  Results (type, -0.0, NaN, range), errors and
-- callee switches must match stock.
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local mi, ma = math.mininteger, math.maxinteger
local vals = {0, -0.0, 1, -1, 2.5, -2.5, 0.5, -0.5, 1e300, -1e300, 0/0,
  1/0, -1/0, ma, mi, 2^63, -2^63, 2^53 + 2, -2^53 - 2, 4503599627370495.5,
  -4503599627370495.5, 1e-310, "4", "-2.5", "x", false, {}}
local function show (x)
  if math.type(x) == "float" then return string.format("%a", x) end
  return tostring(math.type(x)) .. ":" .. tostring(x)
end
local function each (call)
  local t = {}
  for i = 1, #vals do
    local ok, r = pcall(call, vals[i])
    t[#t + 1] = ok and show(r) or r
  end
  return table.concat(t, " ")
end

local mfloor, msqrt, mabs = math.floor, math.sqrt, math.abs
local tab = {fl = math.floor, sq = math.sqrt, ab = math.abs}
FL, SQ, AB = math.floor, math.sqrt, math.abs
for _, k in ipairs{"fl", "sq", "ab"} do
  -- a local of another name
  case("alias.local." .. k, function ()
    local f = tab[k]
    return each(function (v) local y = f(v); return y end)
  end)
  -- a table field
  case("alias.field." .. k, function ()
    if k == "fl" then return each(function (v) local y = tab.fl(v); return y end)
    elseif k == "sq" then return each(function (v) local y = tab.sq(v); return y end)
    else return each(function (v) local y = tab.ab(v); return y end) end
  end)
  -- a parameter
  case("alias.param." .. k, function ()
    local function ap (fn, v) local y = fn(v); return y end
    return each(function (v) return ap(tab[k], v) end)
  end)
end
-- upvalues and globals of other names
case("alias.upval", function ()
  return each(function (v) local y = mfloor(v); return y end) .. " | " ..
         each(function (v) local y = msqrt(v); return y end) .. " | " ..
         each(function (v) local y = mabs(v); return y end)
end)
case("alias.global", function ()
  return each(function (v) local y = FL(v); return y end) .. " | " ..
         each(function (v) local y = SQ(v); return y end) .. " | " ..
         each(function (v) local y = AB(v); return y end)
end)
-- a loop over aliased calls (the inline path every iteration)
case("alias.loop", function (it)
  local f, g, h = tab.fl, tab.sq, tab.ab
  local s, q = 0, 0
  for i = -40, 40 do
    s = s + f(i / 7) + h(i) + f(i * 0.3 + it) + h(i * -0.25)
    q = q + g(i * i)
  end
  return s, math.type(s), q, math.type(q)
end)
-- one site, the callee switches: the three, other C functions (ceil is
-- not among them), a Lua function, a callable table, a non-function
case("alias.switch", function (it)
  local fs = {mfloor, msqrt, mabs, math.ceil, math.tointeger, tostring,
              function (x) return x * 2 end,
              setmetatable({}, {__call = function (_, x) return -x end}),
              mfloor, 42}
  local t = {}
  for i = 1, #fs do
    local fn = fs[i]
    local ok, y = pcall(function () local r = fn(-2.5 + it % 3); return r end)
    t[i] = ok and show(y) or tostring(y)
  end
  return table.concat(t, " ")
end)
-- the C function's push stays in the dead slot above the result
case("alias.deadslot", function ()
  local f = tab.fl
  local function probe () return select(2, debug.getlocal(2, 3)) end
  local function g (v)
    local y = f(v)
    local z = probe()
    return y, z
  end
  local a, b = g(2.5)
  local c, d = g(7)
  return show(a), tostring(b), show(c), tostring(d)
end)
-- errors raised by the real call name the callee as stock does
case("alias.errors", function ()
  local t = {}
  for _, f in ipairs{mfloor, msqrt, mabs} do
    t[#t + 1] = select(2, pcall(function () local y = f(nil); return y end))
    t[#t + 1] = select(2, pcall(function () local y = tab.fl({}); return y end))
  end
  return table.concat(t, "|")
end)
