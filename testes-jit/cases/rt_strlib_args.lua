-- runtime: string-library argument and result fast paths (M6 string track).
-- 1. byte/sub/char/len/rep/upper/lower/find/match/gmatch/gsub read string
--    and integer arguments straight from the stack; anything else (floats,
--    numeric strings, numbers as strings, nil, absent, wrong types) goes
--    through luaL_check*, with the same coercions and error messages.
-- 2. One-byte strings are pre-created (string.char, sub, captures, '..').
-- 3. Class items in 'item*'/'item+' and in the start filter are scanned
--    with the class decoded once; '^item*' in find/match skips 'match'.
-- Expected output is that of the stock interpreter (the generic paths).
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local function errs(f, ...)
  local ok, e = pcall(f, ...)
  if ok then return "ok" end
  return tostring(e)
end

case("rt.byte.args", function(i)
  local s = "hello" .. i
  return s:byte(), s:byte(2), s:byte(-1), s:byte(2.0), s:byte("3"),
         s:byte(" 4 "), s:byte(0), s:byte(100), s:byte(-100),
         s:byte(2, 4), s:byte(3, 2), s:byte(nil, 2), s:byte(4, nil),
         string.byte(12345, 2), string.byte(1.5, 2),
         errs(string.byte, s, 1.5), errs(string.byte, s, "x"),
         errs(string.byte, s, 1, {}), errs(string.byte), errs(string.byte, {}),
         errs(string.byte, s, math.huge)
end)

case("rt.sub.args", function(i)
  local s = "abcdef" .. i
  return s:sub(2), s:sub(2, 3), s:sub(-3), s:sub(3, 3), s:sub(0), s:sub(5, 2),
         s:sub(2.0, "4"), s:sub(math.mininteger, math.maxinteger),
         s:sub(-100, 1), string.sub(123456, 2, 3), string.sub(1e100, 1, 3),
         errs(string.sub, s), errs(string.sub, s, 1.25),
         errs(string.sub, s, 1, "y"), errs(string.sub, nil, 1),
         errs(string.sub, s, nil)
end)

case("rt.char.args", function(i)
  local t = {}
  for k = 0, 255, 17 do t[#t + 1] = string.char(k) end
  local big = {}
  for k = 1, 40 do big[k] = 65 + (k + i) % 26 end
  return table.concat(t), string.char(), string.char(65, 66.0, "67"),
         string.char(table.unpack(big, 1, 16)), string.char(table.unpack(big)),
         errs(string.char, 256), errs(string.char, -1), errs(string.char, 1.5),
         errs(string.char, 65, "x"), errs(string.char, 65, nil),
         errs(string.char, table.unpack(big, 1, 20), 300),
         string.char(i % 256) == string.sub(string.char(0, i % 256), 2)
end)

case("rt.len_rep_case", function(i)
  local long = string.rep("aBc", 30 + i % 3)
  return string.len("abc"), string.len(123), errs(string.len, nil),
         string.rep("ab", 3), string.rep("ab", 3.0, ","), string.rep(5, "2"),
         errs(string.rep, "x", 1.5), errs(string.rep, {}, 1),
         string.upper("abc" .. i), string.lower("ABC" .. i), string.upper(12.5),
         #string.upper(long), string.lower(long):sub(1, 9), string.upper(""),
         errs(string.upper), errs(string.lower, {})
end)

case("rt.find.anchored_star", function(i)
  local s = "  \t\n x" .. i
  return s:find("^[ \t\r\n]*"), s:find("^[ \t\r\n]*", 3), s:find("^[ \t\r\n]*", 6),
         s:find("^[ \t\r\n]*", 100), s:find("^%s*"), s:find("^%S*"),
         ("aaab"):find("^a*"), ("aaab"):find("^b*"), (""):find("^.*"),
         ("xyz"):find("^.*", 2), ("x$$"):find("^$*"), ("$$x"):find("^$*"),
         s:match("^[ \t\r\n]*"), ("123abc"):match("^%d*"), ("abc"):match("^%d*"),
         ("AbC9"):match("^%u*"), ("abc"):match("^%A*"), ("**x"):match("^%**"),
         ("%%x"):match("^%%*"), ("abc"):find("^[^c]*"), ("a]b"):find("^[]a]*"),
         errs(string.find, "a", "^[a*"), errs(string.find, "a", "^%"),
         errs(string.find, "a", "^(*"), errs(string.find, "a", "^%1*"),
         errs(string.find, "a", "^%b*"), ("((x"):find("^(*"),
         ("aab"):find("^a*b"), ("aab"):find("^a*", -1), ("aa"):find("^a-"),
         s:find("^ *", 1, true)
end)

case("rt.class_scan", function(i)
  local text = "Lorem ipsum, dolor sit amet. 12 ab_cd" .. i
  local words = {}
  for w in text:gmatch("%a+") do words[#words + 1] = w end
  local nd = {}
  for w in text:gmatch("%A+") do nd[#nd + 1] = w end
  local up = text:gsub("(%a)(%a*)", function(a, b) return a:upper() .. b end)
  return table.concat(words, "|"), table.concat(nd, "|"), up,
         text:gsub("%w+", "<%0>"), text:gsub("%p", ""), text:gsub("%s+", "_"),
         text:find("%d+"), text:match("%x+"), text:match("%l+", 7),
         text:gsub("%z", "Z"), ("a\0b\0"):gsub("%z", "Z"), ("a\0b"):gsub("%Z+", "<%0>"),
         text:gsub("[%a,]+", "."), text:gsub("[^%s]+", "#"), text:match("%u%l*"),
         ("xxyy"):match("x*y+"), ("xxyy"):match("(x*)(y-)$"),
         errs(string.gsub, "abc", "%g+", "%2")
end)

-- one-byte strings are ordinary interned strings: equal, usable as keys,
-- and never collected while in use
case("rt.onechar", function(i)
  local t = {}
  for k = 0, 255 do t[string.char(k)] = k end
  collectgarbage()
  local n = 0
  for k = 0, 255 do
    local c = ("x" .. string.char(k)):sub(2)
    if t[c] == k and c == string.char(k) and #c == 1 then n = n + 1 end
  end
  local a = "a"
  return n, ("abc"):sub(2, 2) == "b", rawequal(a, string.char(97)),
         ("z"):rep(1), tostring(5), ("" .. 7), i
end)
