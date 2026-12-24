-- The string library: positions, patterns, format, pack, conversions.
local L = dofile "../_lib.lua"
local case, p, try = L.case, L.p, L.try
local S = "hello world"
local idx = {0, 1, 2, 5, 11, 12, -1, -3, -11, -12, 100, -100, math.maxinteger, math.mininteger}
for _, i in ipairs(idx) do
  local t = {}
  for _, j in ipairs(idx) do t[#t + 1] = S:sub(i, j); t[#t + 1] = select("#", S:byte(i, j)) .. tostring((S:byte(i, j))) end
  print(i, S:sub(i), S:byte(i), S:find("o", i), S:find("", i), S:match("%w+", i), table.concat(t, "|"))
end
case("basic", function(i) return S:len(), S:upper(), ("ABC"):lower(), S:reverse(), S:rep(2, "-"), S:rep(0), S:rep(1, "x"), ("x"):rep(-1), (""):rep(1000), string.char(), string.char(65, 0, 255), ("a\0b"):len(), #("a\0b"):rep(3, "\0") end)
case("order", function(i) local t = {"b", "a", "", "a\0b", "a\0a", "ab", "A", "aa", "\255", "é"}; table.sort(t); local r = {} for k, v in ipairs(t) do r[k] = ("%q"):format(v) end return table.concat(r, " "), "a" < "a\0", "Z" < "a", "a" <= "a", "10" < "9" end)
-- find and match: every item of patterns
for _, t in ipairs{{"%d+", "ab12cd"}, {"^%a+", "ab12"}, {"^%d", "ab12"}, {"%d$", "ab12"}, {"(%a)(%d)", "ab12"}, {"()b()", "abc"}, {"a-b", "aaab"}, {"a*b", "aaab"}, {"a?b?c", "xbc"}, {".-", "abc"}, {"[a-c]+", "xxabcab"},
    {"[^a-c]+", "abxyc"}, {"[%w_]+", "--a_1--"}, {"[]]", "a]"}, {"[^]]", "]a"}, {"[a-]", "-"}, {"[%]]", "]"}, {"%b()", "f(a(b)c)d"}, {"%b\"\"", "x\"y\"z"}, {"%f[%w]%w+", "  word"}, {"%f[%W]", "word "}, {"(a)(b)%2%1", "abba"},
    {"%s%S", "a b"}, {"%p", "a.b"}, {"%c", "a\tb"}, {"%x+", "xyzBEEFg"}, {"%u%l", "aBc"}, {"%g+", " ab "}, {"%.", "a.b"}, {"\0", "a\0b"}, {"[\0-\31]", "a\1"}, {"(.)%1", "abccd"}, {"^(a*)$", "aaa"}, {"x*", "aaa"}, {"((a)(b))", "ab"},
    {"%", "a"}, {"[a", "a"}, {"[a-", "a"}, {"(a", "a"}, {"a)", "a"}, {"%1", "a"}, {"(a)%2", "aa"}, {"%b", "a"}, {"%f", "a"}, {"%bx", "a"}, {"[%", "a"}, {"[]", "a"}, {"(()", "a"}, {"$", "a$"}, {"a$b", "a$b"}, {"^", "abc"}, {"[%a-z]", "-"}} do
  local pat, s = t[1], t[2]
  local fg = L.show(pcall(string.gsub, s, pat, "<%0>"))
  print(L.show(pat, s), L.show(pcall(string.find, s, pat)), L.show(pcall(string.match, s, pat)), fg, L.show(pcall(string.find, s, pat, 2)), L.show(string.find(s, pat, 1, true)))
end
case("gsub", function(i)
  local n = 0
  return S:gsub("o", "0"), S:gsub("l", {l = "L"}), S:gsub("%w+", function(w) n = n + 1; if n % 2 == 0 then return w:upper() end end), S:gsub("", "-"), S:gsub("(h)(e)", "%2%1%%%0"), S:gsub("o", "x", 1), S:gsub("o", "x", 0), S:gsub("%w", {h = false, e = 1, o = 2.5}), ("abc"):gsub("%w", "%0%0"), ("a,b,,c"):gsub(",", ";", 2)
end)
for _, f in ipairs{function() return ("x"):gsub("x", "%2") end, function() return ("x"):gsub("x", "%a") end, function() return ("x"):gsub("x", {x = {}}) end, function() return ("x"):gsub("x", 1) end, function() return ("x"):gsub("x", true) end, function() return ("x"):gsub("x", "%") end,
    function() return ("x"):gsub("x", function() error("cb", 0) end) end, function() return ("a"):rep(300000):find(("a?"):rep(300000)) end, function() return ("a"):rep(210000):match(("(a)"):rep(33)) end, function() return ("x"):gsub("(x)", function() return {} end) end} do print((L.show(pcall(f)):gsub("^(.-)[%w.]+:%d+: ", "%1"))) end
case("gmatch", function(i) local r = {} for k, v in ("a=1, b=2; c=33"):gmatch "(%w+)=(%w+)" do r[#r + 1] = v .. k end for w in ("one two"):gmatch "%a+" do r[#r + 1] = w end for q in ("abc"):gmatch "" do r[#r + 1] = "." end for a in ("aXbX"):gmatch("X()", 3) do r[#r + 1] = a end for x in ("abc"):gmatch "^a" do r[#r + 1] = x end return table.concat(r, " ") end)
-- format: every conversion with flags, widths and kinds of arguments
local args = {0, 1, -1, 42, -42.0, 255, 3.14159, -0.0, 1e100, 2 ^ 63, 1 / 0, -1 / 0, math.maxinteger, math.mininteger, "7", "x"}
for _, f in ipairs{"%d", "%5d", "%-5d|", "%05d", "%+d", "% d", "%.3d", "%i", "%x", "%X", "%#x", "%o", "%c", "%e", "%.2E", "%f", "%.0f", "%10.3f", "%-10.1f|", "%+.1f", "%g", "%.3G", "%#g", "%a", "%.1A", "%s", "%.2s", "%10s", "%-6s|", "%q"} do
  local t = {}
  for i, a in ipairs(args) do local ok, r = pcall(string.format, f, a); t[i] = ok and r or r:gsub("bad argument #2 to 'format' ", "") end
  print(f, table.concat(t, " "))
end
for _, f in ipairs{"%", "%y", "%10", "%123d", "%.123d", "%0", "%-", "%#s", "%5q", "%d", "%s", "%ld", "%.20s", "%%", "a%%b%", "% c", "%#i", "%+s", "%.3c", "%---5d"} do print(f, L.show(pcall(string.format, f))) end
case("fmt", function(i) return ("%s %s %s"):format(nil, true, i > 0), ("%q"):format('a\n"\\\0\r1\200'), ("%q %q %q"):format(1.5, math.mininteger, 1 / 0), ("%s"):format(setmetatable({}, {__tostring = function() return "T!" end})), ("%-5s%5s"):format("ab", "cd"), ("%.3s"):format "abcdef", ("%s"):format(("x"):rep(600)):len(), ("%c%c"):format(0, 65), ("%5.1s|"):format "abc" end)
try(string.format, "%q", {}); try(string.format, "%s", setmetatable({}, {__tostring = function() return {} end})); try(string.format, "%d", 1.5); try(string.format, "%.99f", 1e300); try(string.format, "%s"); try(string.format, "%5s", "a\0b"); try(string.format, "%s", "a\0b"); try(string.format, "%.500f", 1)
-- pack and unpack
for _, t in ipairs{{"b", -1}, {"B", 255}, {"h", -2}, {">H", 258}, {"<i4", -5}, {">I3", 70000}, {"=j", -1}, {"i16", -2}, {">I16", 5}, {"f", 1.5}, {"d", -0.1}, {"n", 1e10}, {"z", "ab"}, {"s1", "abc"}, {">s4", "x"}, {"c5", "ab"}, {"!4 b i4", 1, 2}, {"!8 i1 !2 i8", 1, 2}, {"<!4 i1 Xi4 i1", 3, 4}, {"b x b", 1, 2},
    {"T", 9}, {"J", -1}, {"l", 7}, {"i7", -3}, {"b", 128}, {"B", -1}, {"i17", 1}, {"i0", 1}, {"y", 1}, {"c", "a"}, {"c1", "abc"}, {"z", "a\0b"}, {"s1", ("x"):rep(300)}, {"X", 1}, {"Xz", 1}, {"!3 i4", 1}, {"!17 i4", 1}, {"i", 1.5}, {"i", "x"}, {"I2", 65536}, {" < > = b", 1}, {"xx"}, {"!", 1}, {"i4 i4", 1}} do
  local ok, s = pcall(string.pack, table.unpack(t))
  print(L.show(table.unpack(t, 1, 2)):sub(1, 40), ok and (s:sub(1, 40):gsub(".", function(c) return ("%02x"):format(c:byte()) end)) or s, ok and L.show(pcall(string.unpack, t[1], s)):sub(1, 60), L.show(pcall(string.packsize, t[1])))
end
case("unpack", function(i) local s = string.pack("<i4 i4 z d", i % 2, -7, "str", 0.5); local a, b, z, d, pos = string.unpack("<i4 i4 z d", s); return a, b, z, d, pos, (string.unpack("<i4", s, 5)), (string.unpack("B", s, -1)) end)
try(string.unpack, "i4", "abc"); try(string.unpack, "z", "abc"); try(string.unpack, "s1", "\5ab"); try(string.unpack, "i4", "abcd", 6); try(string.unpack, "i9", ("\255"):rep(8) .. "\1"); try(string.unpack, "I9", ("\1"):rep(9)); try(string.unpack, "c10", "abc"); try(string.unpack, "b", "", 2)
-- tostring, tonumber, and what the compiler and tonumber read alike
for _, s in ipairs{"0", " 12 ", "0x1F", "-0x1f", "1e2", "1E-2", ".5", "5.", "0x.8p1", "0x1p-1074", "1e309", "-1e309", "0x7fffffffffffffff", "0xffffffffffffffff", "0x1ffffffffffffffff", "9223372036854775807", "9223372036854775808", "-9223372036854775808", "-9223372036854775809", "", " ", "1 2", "1e", "0x", "0xg", "1.2.3", "--1", "- 1",
    "+1", "inf", "nan", "0b1", "1_0", "\t7\n", "1\0", "1e+", "0x1p", "1f", "0e12", "00012", "1e1000000", ("1"):rep(300), "0." .. ("0"):rep(300) .. "1", "0x" .. ("0"):rep(100) .. "1", "infinity", "0x1.8", "0x1p99999"} do
  local n = tonumber(s); print(L.show(s):sub(1, 50), L.show(n), tostring(n), L.show(math.tointeger(s)), L.show(pcall(function() return s + 0 end)))
end
for b = 2, 36, 5 do local t = {} for _, s in ipairs{"0", "10", "zz", "-11", "7", " 1a ", "Z", "", "1.0", ("1"):rep(70)} do t[#t + 1] = tostring(tonumber(s, b)) end print(b, table.concat(t, " ")) end
try(tonumber, "1", 1); try(tonumber, "1", 37); try(tonumber, 1, 10); try(tonumber); try(tonumber, {}); try(tonumber, "a", "x")
for _, n in ipairs{0.1, 1 / 3, 1e15, 1e16, 1e17, 123456789012345.0, 2 ^ 53, 1e-5, 1e-4, 5e-324, 1.7976931348623157e308, -0.0, 100.0, 1e100, 3.0, 0.1 + 0.2, 123456.789e3} do print(tostring(n), n .. "", ("%.14g"):format(n), tonumber(tostring(n)) == n, -n) end
case("concat", function(i) local s = "" for k = 1, 30 do s = s .. k .. "," .. k / 2 .. ";" end return s, 1 .. 2 == "12", -1 .. "", 1.0 .. "|" .. -0.0 .. "|" .. 2 ^ 63 end)
case("concaterr", function() local t = {}; return "a" .. t.x .. "b" end); case("concaterr2", function() local a, b = 1, {}; return a .. b end); case("concaterr3", function() return "a" .. true end)
case("coerce", function(i) return "10" + 5, "0x10" * 2, "3" // 1, "7.5" % 2, " 5 " - 0, "2" ^ 2, -"3", "10" / "4", pcall(function() return "3" | 4 end), pcall(function() return ~"0" end) end)
case("coerceerr", function() return "abc" + 1 end); case("coerceerr2", function() return 1 < "2" end); case("coerceerr3", function() return "x" | 1 end); case("coerceerr4", function() return -"x" end); case("coerceerr5", function() return 2 ^ 53 | 1.5 end)
-- buffers that grow, long results
case("long", function(i) local t = {} for k = 1, 100 do t[k] = ("%d:%s"):format(k, ("z"):rep(k)) end local s = table.concat(t); return #s, #s:upper():reverse(), #s:gsub("z", "yy"), s:sub(-5), s:find("100:", 1, true), select(2, s:gsub("%d+", "")) end)
try(string.rep, "x", 1 << 60); try(string.rep, "ab", math.maxinteger, "c"); try(string.char, 256); try(string.char, -1); try(string.byte, "a", 1, 2, 3); try(("x").rep); try(string.sub); try(string.len, {}); try(string.dump, print)
