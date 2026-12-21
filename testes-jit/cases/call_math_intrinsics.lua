-- math.sqrt/floor/abs through compiled calls whose callee is a local named
-- 'f' (the real call: the inline builtins pick their sites by name, see
-- call_intr_math.lua); results (type, -0.0, NaN), callee switches, hooks
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local sqrt, floor, abs, ceil = math.sqrt, math.floor, math.abs, math.ceil
local mi, ma = math.mininteger, math.maxinteger
local vals = {0, -0.0, 1, -1, 2.5, -2.5, 0.5, -0.5, 1e300, -1e300, 0/0,
  -(0/0), 1/0, -1/0, ma, mi, 2^63, -2^63, 2^63 - 1024, -2^63 + 1024,
  2^53 + 2, -2^53 - 2, 4503599627370495.5, -4503599627370495.5, 1e-310,
  -1e-310, "4", "-2.5", "x", false, {}}
local function show (x)
  if math.type(x) == "float" then return string.format("%a", x) end
  return tostring(math.type(x)) .. ":" .. tostring(x)
end
for _, fname in ipairs{"sqrt", "floor", "abs"} do
  local f = math[fname]
  case("intr." .. fname, function ()
    local t = {}
    for i = 1, #vals do
      local ok, r = pcall(function (v) local y = f(v); return y end, vals[i])
      t[#t + 1] = ok and show(r) or r
    end
    return table.concat(t, " ")
  end)
end
case("intr.errors", function ()
  local t = {}
  for _, f in ipairs{sqrt, floor, abs} do
    t[#t + 1] = select(2, pcall(function () local y = f(nil); return y end))
    t[#t + 1] = select(2, pcall(function () local y = f({}); return y end))
  end
  return table.concat(t, "|")
end)
case("intr.loop", function (it)
  local s, g = 0, 0
  for i = -40, 40 do
    s = s + floor(i / 7) + abs(i) + floor(i * 0.3) + abs(i * -0.25)
    g = g + sqrt(i * i)
  end
  return s, math.type(s), g, math.type(g)
end)
-- the callee changes between calls: other C functions, Lua functions
case("intr.switch", function (it)
  local fs = {sqrt, ceil, floor, function (x) return x * 2 end, abs,
              math.tointeger, print and math.exp}
  local t = {}
  for i = 1, #fs do local f = fs[i]; local y = f(-2.5 + it % 3); t[i] = show(y) end
  return table.concat(t, " ")
end)
-- call hooks still see the call
case("intr.hook", function (it)
  local n = 0
  debug.sethook(function () if debug.getinfo(2, "f").func == sqrt then n = n + 1 end end, "c")
  local s = 0
  for i = 1, 10 do s = s + sqrt(i) end
  debug.sethook()
  return n, s
end)
