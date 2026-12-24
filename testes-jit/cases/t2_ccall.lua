-- tier 2: pure C functions of floats called from registers (t2_fcall*): what
-- they give for special values, that all registers in use survive the call
-- (point t2.call.saves), and '^'
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local huge = math.huge
local function show (x)
  if math.type(x) == "float" then return x ~= x and "nan" or string.format("%a", x) end
  return type(x) == "table" and "table" or tostring(x)
end
local vals = {0.0, -0.0, 0.3, -0.7, 1.0, -1.0, 2.5, -2.5, 1e300, -1e300,
              1e-310, huge, -huge, 0/0, 0, 1, -1, 7, -7, math.maxinteger,
              math.mininteger}
local one = {"exp", "log", "sin", "cos", "tan", "asin", "acos", "atan", "sqrt"}
for _, name in ipairs(one) do
  local f = load("local f = math." .. name .. [[
    return function (t, r)
      for i = 1, #t do local y = f(t[i] + 0); r[i] = y end
      local s = 0.0                      -- (an argument in a register)
      for i = 1, 20 do s = s + f(i * 0.04) end
      return s
    end]])()
  case("ccall." .. name, function ()
    local r = {}
    local s = f(vals, r)
    for i = 1, #r do r[i] = show(r[i]) end
    return show(s), table.concat(r, " ")
  end)
end

-- two arguments: math.fmod (integers: not this code), math.atan, '^'
local fmod, atan = math.fmod, math.atan
local function two (x, y, n)
  local a, b, c, d, e = 0, 0, 0, 0, 0
  for i = 1, n do
    a = fmod(x, y); b = atan(x, y); c = x ^ y; d = x ^ 2; e = 2 ^ y
  end
  return a, b, c, d, e
end
for _, x in ipairs(vals) do
  case("ccall2 " .. show(x), function ()
    local r = {}
    for _, y in ipairs(vals) do
      local ok, a, b, c, d, e = pcall(two, x, y, 3)
      r[#r + 1] = ok and table.concat({show(a), show(b), show(c), show(d), show(e)}, ",")
                  or a:gsub("^.-:%d+: ", "")
    end
    return table.concat(r, " ")
  end)
end

-- as many values in registers as there are, around the calls
local exp, sin = math.exp, math.sin
local function many (n)
  local a, b, c, d, e, f, g = 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5
  local i1, i2, i3 = 1, 2, 3
  for i = 1, n do
    local x = i * 0.125
    a = a + exp(-x) * b; b = b * 0.5 + sin(a) + c; c = c * 0.25 + d
    d = d * 0.5 + fmod(b, 3.25) + e; e = e * 0.5 + x ^ 0.3 + f
    f = f * 0.5 + g; g = g * 0.25 + a * 0.125
    i1 = i1 + i; i2 = i2 ~ i1; i3 = i3 + (i2 & i)
  end
  return a, b, c, d, e, f, g, i1, i2, i3
end
case("ccall.many", function ()
  local r = {many(50)}
  for i = 1, #r do r[i] = show(r[i]) end
  return table.concat(r, " ")
end)

-- the pushed result in the dead slot above the call, and other arguments late
local function dead (f, x, n)
  local r
  for i = 1, n do
    r = f(x)
    if i == n then
      local t = {}
      for k = 1, 20 do
        local nm, v = debug.getlocal(1, k)
        if nm == nil then break end
        t[k] = type(v) == "function" and "f" or show(v)
      end
      return table.concat(t, " ")
    end
  end
end
case("ccall.dead", function () return dead(exp, 0.5, 9), dead(sin, 2, 9) end)
case("ccall.late", function (it)
  local function g (t)
    local s = 0.0
    for i = 1, #t do s = s + exp(t[i]) end
    return s
  end
  return pcall(g, {1.0, 2.0, it % 7 == 3 and "3" or it % 7 == 4 and "x" or 3, 4.0})
end)

-- a field that is nil at times: the baked access leaves the region, until a
-- version has the code of tier 1
local C = {}; C.__index = C
function C:next (x)
  local v = self.spare
  if v then self.spare = nil; return v end
  self.spare = x * 0.5
  return x
end
case("ccall.spare", function ()
  local o = setmetatable({spare = 1.5, k = 0}, C)
  local s = 0.0
  for i = 1, 300 do s = s + o:next(i * 1.0) * exp(-i * 0.01) end
  C.spare = 7.25                           -- (the class has it now)
  for i = 1, 5 do s = s + o:next(i * 1.0) end
  C.spare = nil
  return show(s), show(o.spare)
end)
