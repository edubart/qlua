-- M5 emit: arithmetic float fast paths (float x float before the generic
-- tonumber path; float constant K first) and their boundaries; run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local mt = setmetatable({}, { __add = function () return "mm+" end,
  __mul = function () return "mm*" end, __div = function () return "mm/" end,
  __sub = function () return "mm-" end })
local vals = { 1.5, -0.0, 2.25, 3, math.maxinteger, "2", "0x10",
               " 1.5e1 ", mt, 1e308, -1e308, math.mininteger }
local function one (i, a, b, r)
  local ok, v = pcall(function () return a + b end); r[#r + 1] = tostring(ok) .. tostring(v)
  ok, v = pcall(function () return a - b end); r[#r + 1] = tostring(ok) .. tostring(v)
  ok, v = pcall(function () return a * b end); r[#r + 1] = tostring(ok) .. tostring(v)
  ok, v = pcall(function () return a / b end); r[#r + 1] = tostring(ok) .. tostring(v)
  ok, v = pcall(function () return a * 2.5 end); r[#r + 1] = tostring(ok) .. tostring(v)
  ok, v = pcall(function () return a + 0.5 end); r[#r + 1] = tostring(ok) .. tostring(v)
  ok, v = pcall(function () return a / 4.0 end); r[#r + 1] = tostring(ok) .. tostring(v)
  ok, v = pcall(function () return a ^ 2.0 end); r[#r + 1] = tostring(ok) .. tostring(v)
  local x = (i % 3 == 0) and 1.25 or i
  r[#r + 1] = math.type(x * x + x - x / 2)
end
case("arith.floatpath", function (i)
  local r = {}
  for j = 1, #vals do
    for k = 1, #vals do one(i + j + k, vals[j], vals[k], r) end
  end
  return #r, table.concat(r, " ")
end)
