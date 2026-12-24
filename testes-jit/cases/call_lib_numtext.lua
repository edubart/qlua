-- Numbers made text without 'sprintf' (luaJ_num2str, 'scaled', 'shortest', ljit_r_lib.c):
-- tostring, '..', table.concat, and '%s', '%d', '%x', '%.<k>f' of string.format,
-- against forms that are left to the library ('%+.2f', '%.15g', ...); and their
-- guards (points t1.lib.num.*, fixed.*, tostr.*, fmt.*, t1.concat.num).
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local fmt = string.format

local vals = {0.0, -0.0, 0.5, 1.5, 2.5, 0.125, 0.375, -0.125, 0.1, 0.2, 0.1 + 0.2, 1 / 3, 1e-4, 0.00012345, 9.9e-5, 1e-5, 1e-300,
  5e-324, 1e14, 999999999999999.0, 999999999999999.9, 1e15, 1e16, 123456789012345.6, 2^53, 2^63, 1e18, 8.99e18, 9.1e18, 1e19, 1e22,
  1e300, math.huge, -math.huge, 0.3, 4.35, 1.005, 2.675, 99.995, 1234567.891, 1e9 + 0.5, 0.0000005, 1.0000001, 1.23456789e8, 7, -7, 0,
  math.maxinteger, math.mininteger}
math.randomseed(17)
local R = math.random
for i = 1, 1500 do
  vals[#vals + 1] = R(-1000, 1000) / 8
  vals[#vals + 1] = R(0, 100000) / 100
  vals[#vals + 1] = (R() - 0.5) * 10.0 ^ R(-6, 18)
  vals[#vals + 1] = R(-1000000, 1000000) / 10 ^ R(0, 9)
  vals[#vals + 1] = (2 * R(-1000, 1000) + 1) / 2 ^ R(1, 11)      -- ties
  vals[#vals + 1] = R(1, 999) * 10.0 ^ R(-7, 16)
  vals[#vals + 1] = R(0) >> R(0, 63)
end
local bad = 0
local function same (x, a, b) if a ~= b then bad = bad + 1; if bad < 20 then print("BAD", fmt("%a", x), a, b) end end end
for _, x in ipairs(vals) do
  local want
  if math.type(x) == "integer" then
    want = fmt("%i", x)
    same(x, fmt("%x", x), fmt("%.1x", x))
  else
    want = fmt("%.15g", x)
    if tonumber(want) ~= x then want = fmt("%.17g", x) end
    if not want:find("[^-0-9]") then want = want .. ".0" end
  end
  local s = tostring(x) same(x, s, want)
  s = fmt("%s", x) same(x, s, want)
  s = "a" .. x same(x, s, "a" .. want)
  s = x .. "a" same(x, s, want .. "a")
  s = table.concat({x, "b", x}, ",") same(x, s, want .. ",b," .. want)
  for k = 0, 9 do
    s = fmt("%." .. k .. "f", x) same(x, s, (fmt("%+." .. k .. "f", x):gsub("^%+", "")))
  end
  s = fmt("%f", x) same(x, s, (fmt("%+f", x):gsub("^%+", "")))
  s = fmt("%.f", x) same(x, s, (fmt("%+.f", x):gsub("^%+", "")))
  for _, f in ipairs{"%12.2f", "%-12.2f", "%012.2f", "%3.1f"} do
    s = fmt(f .. "|", x) same(x, s, fmt((f:gsub("f", "") .. "f|"), x))
  end
end
print("bad", bad)
case("fixed", function ()
  local r = {}
  for i = 1, 45 do
    r[i] = fmt("%.0f %.1f %8.2f|%-9.3f|%09.3f %f", vals[i], vals[i], vals[i], vals[i], vals[i], vals[i])
  end
  return table.concat(r, " ")
end)
case("nan", function () return (tostring(0/0):gsub("-", "")), (fmt("%.1f %s", 0/0, 0/0):gsub("-", "")), ("" .. 0/0):gsub("-", "") end)
case("widths", function ()
  return fmt("%5s|%-5s|%3s|%-3s|%s|%40s", "abc", "abc", "abcd", "abcd", 12, "x"), fmt("%5s|%-6s|%x|%8x|%-8x|%08x", 1.5, -3, 255, 255, 255, 255)
end)
-- a number is no string to a metamethod
local T = setmetatable({}, {__concat = function (a, b) return (math.type(a) or type(a)) .. "," .. (math.type(b) or type(b)) end})
case("concat.num", function ()
  local a, b, c, d = 1 .. T, T .. 2, T .. 2.5, "a" .. 1 .. T
  return a, b, c, d
end)
case("concat.err", function () local s = 1 .. {} return s end)
-- arguments
case("tostring.n", function () do local a, b, c = 1, 2, 3 end local s = tostring() return s end)
case("tostring.types", function () local a, b, c, d = tostring(nil), tostring(true), tostring("x"), tostring("y", 1) return a, b, c, d end)
case("tostring.tail", function () return tostring(12) end)
case("tostring.meta", function () local s = tostring(setmetatable({}, {__tostring = function () return "T" end})) return s end)
case("s.zero", function () local s = fmt("%05s", "x") return s end)
-- (the call before leaves a CallInfo: without one, an error frees it each time)
case("s.nul", function () local s = fmt("%5s", "ab"); s = fmt("%5s", "a\0b") return s end)
case("s.nul-", function () local s = fmt("%5s", "ab"); s = fmt("%-s", "a\0b") return s end)
case("s.long", function () local s = fmt("%99s", ("x"):rep(120)) return s end)
case("f.str", function () local s = fmt("%.2f", "1.5") return s end)
case("f.none", function () local s = fmt("%.2f") return s end)
-- metatables of numbers and strings
debug.setmetatable(0, {__tostring = function (x) return "<" .. x .. ">" end})
case("number meta", function () local a, b = tostring(5), fmt("%s %s", 5, 1.5) return a, b, 5 .. "" end)
debug.setmetatable(0, nil)
local mt = getmetatable("")
mt.__tostring = function (s) return "<" .. s .. ">" end
case("string meta", function () local a = tostring("s") return a end)
mt.__tostring = nil
-- 'tostring' may be the only point where a collection runs
do
  local where
  for round = 1, 3 do
    collectgarbage()
    local inside = true
    setmetatable({}, {__gc = function () where = inside and "inside" or "after" end})
    for i = 1, 400000 do local s = tostring(i + 1000 * 400000) end
    inside = false
    collectgarbage()
    print("gc", where)
  end
end

-- floats of 16 and 17 digits, '%g', and reading them back
do
  local fmts = {"%g", "%.14g", "%.15g", "%.16g", "%.17g", "%.1g", "%.0g", "%.18g", "%.19g", "%.12f", "%.19f", "%.20f", "%09.4g", "%-9.3g|"}
  local function f (x)
    local s = tostring(x)
    io.write(s, " ", tonumber(s) == x and "=" or "~", " ", x .. "", " ")
    for i = 1, #fmts do io.write((fmts[i]:format(x)), " ") end
    print()
  end
  for _, x in ipairs{1/3, -2/3, 0.1 + 0.2, 1/7e3, 1/7e4, 1/9e4, 0.001, 0.01, 0.0009999999999999999, 0.00099999, 0.0001, 0.00012345678901234567,
      99999.95, 999999.5, 999999.4, 9.5, 0.95, 2.5, 3.5, 123456789012345.6, 999999999999999.9, 1e15, 1234567890123456.7, 1e17, 1e22,
      0.5, 100.0, 1e8 / 3, 4503599627370497.5, 2^-20, 5e-324, 1/0, -1/0, 0.0, -0.0} do f(x) end
  print(pcall(string.format, "%.005f", 1.5)) print(pcall(string.format, "%.100g", 1.5))
  local function r (s) local v = tonumber(s) return v and ("%a"):format(v) end
  for _, s in ipairs{"0.3333333333333333", "0.33333333333333331", "0.14285714285714285", "9007199254740993.0", "9007199254740995.0",
      "9007199254740993.5", "900719925474099.35", "9999999999999999999e1", "9999999999999999999e19", "9999999999999999999e20", "9007199254740993e3",
      "9999999999999999999e-19", "9007199254740993e-19", "9007199254740993e-20", "0.9007199254740993", "1.0000000000000001110", "1.000000000000000111",
      "4503599627370496.5", "4503599627370497.5", "18014398509481985e-1", "18014398509481987e-1", "-0.12345678901234567", "2040963552996198499e-19"} do io.write(tostring(r(s)), " ") end
  print()
end
