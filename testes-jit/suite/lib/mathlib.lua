-- The math library, utf8 and the bits of numbers.
local L = dofile "../_lib.lua"
local case, p, try = L.case, L.p, L.try
local V = {0, 1, -1, 7, -7, 0.5, -0.5, 1.5, 2.5, -2.5, 1e15, 2 ^ 53, 2 ^ 63, -2 ^ 63, 1e308, math.huge, -math.huge, 0 / 0, -0.0, math.maxinteger, math.mininteger, "3", "x"}
for _, f in ipairs{"abs", "ceil", "floor", "sqrt", "sin", "cos", "tan", "asin", "acos", "atan", "exp", "log", "deg", "rad", "modf", "frexp", "tointeger", "type"} do
  local g = math[f]
  if g then
    -- through a loop with the function in a local, a field and called with an integer that turns into a float
    local h = load("local v = ... local r, q for i = 1, 4 do r, q = math." .. f .. "(v) end return r, q", "=h")
    local t = {}
    for i, v in ipairs(V) do
      if f == "frexp" and type(v) == "number" and v - v ~= 0 then v = 1 end   -- (C does not say what the exponent is)
      local s = L.show(pcall(h, v))
      if s ~= L.show(pcall(function(x) local a, b = g(x) return a, b end, v)) and not s:find "bad arg" then print("differs", f, v, s) end
      t[i] = s:gsub("^true ", ""):gsub("(%d%.%d%d%d%d%d%d%d%d%d%d%d%d)%d+", "%1")
    end
    print(f, table.concat(t, " | "))
  end
end
for _, f in ipairs{"fmod", "atan", "log", "max", "min", "ult", "ldexp", "pow"} do
  if math[f] then
    local h = load("local a, b = ... local r for i = 1, 4 do r = math." .. f .. "(a, b) end return r", "=h")
    for _, a in ipairs(V) do local t = {} for _, b in ipairs(V) do t[#t + 1] = L.show(pcall(h, a, b)):gsub("^true ", ""):gsub("(%d%.%d%d%d%d%d%d%d%d%d%d%d%d)%d+", "%1"):gsub("bad argument", "bad") end print(f, L.show(a), table.concat(t, " ")) end
  end
end
p(math.max(3, 1.5, 4, -2), math.min(3, 1.5, 4, -2), math.max(1), math.max(1, 1.0), math.max(1.0, 1), math.pi, math.huge, math.maxinteger + 1 == math.mininteger)
for _, f in ipairs{"abs", "max", "floor", "fmod", "random", "tointeger", "type", "ult", "log", "sqrt"} do if f ~= "random" then try(math[f]) end try(math[f], {}); try(math[f], nil) end
-- random: the sequence of a seed is fixed
math.randomseed(42); local a = {math.random(100), math.random(100), math.random(), math.random(-5, 5), math.random(0)}; math.randomseed(42)
p(a[1] == math.random(100), a[2] == math.random(100), a[3] == math.random(), a[4] == math.random(-5, 5), a[5] == math.random(0)); p(table.unpack(a))
math.randomseed(1, 2); p(math.random(1 << 40), math.random(math.mininteger, math.maxinteger), math.random(3, 3), math.random(10)); math.randomseed(7.0); try(math.randomseed, 7.5); p(math.random(1000))
case("random", function(i) if i > 1 then return 0 end math.randomseed(9); local c, s = {}, 0 for k = 1, 3000 do local v = math.random(6); c[v] = (c[v] or 0) + 1; local f = math.random(); if f < 0 or f >= 1 then s = s + 1 end end return s, table.unpack(c) end)
try(math.random, 0, -1); try(math.random, 1, 2, 3); try(math.random, 2, 1); try(math.random, 1.5); try(math.randomseed, {}); try(math.random, -1)
-- floats and integers next to each other
case("conv", function(i) local s = {} for k = -3, 3 do local f = k / 2; s[#s + 1] = f // 1 .. " " .. math.floor(f) .. " " .. math.ceil(f) .. " " .. f % 1 .. " " .. (math.tointeger(f) or "-") end return table.concat(s, ",") end)
case("cmp", function(i)
  local n, big = 0, {2 ^ 53, 2 ^ 53 + 2, 2 ^ 63, -2 ^ 63, 9007199254740993, math.maxinteger, math.mininteger, 0.5, -0.5, 0 / 0, 1 / 0}
  for a = 1, #big do for b = 1, #big do local x, y = big[a], big[b]; n = n * 3 + (x < y and 1 or 0) + (x <= y and 2 or 0) - (x == y and 1 or 0); n = n % 1000003 end end
  return n
end)
case("isprime", function(i) local c = 0 for n = 2, 300 do local ok = true for d = 2, math.floor(math.sqrt(n)) do if n % d == 0 then ok = false break end end if ok then c = c + 1 end end return c end)
case("gcd", function(i) local function gcd(a, b) while b ~= 0 do a, b = b, a % b end return a end return gcd(1071, 462), gcd(2 ^ 40, 6), gcd(-12, 18), gcd(12.5, 5) end)
-- utf8
local U = {"", "abc", "é€𐍈", "\u{7FFFFFFF}", "a\0b", "\xff", "a\x80", "\xc0\x80", "\u{D800}", "\xe2\x82", "日本語", "\xf4\x90\x80\x80", "\xed\x9f\xbf"}
for _, s in ipairs(U) do
  print(L.show(s), L.show(utf8.len(s)), L.show(utf8.len(s, 1, -1, true)), L.show(pcall(utf8.codepoint, s, 1, -1)), L.show(pcall(utf8.codepoint, s, 1, -1, true)), L.show(pcall(utf8.offset, s, 2)), L.show(pcall(utf8.offset, s, -1)), L.show(pcall(utf8.len, s, 2)))
  print(L.show(pcall(function() local t = {} for q, c in utf8.codes(s) do t[#t + 1] = q .. ":" .. c end return table.concat(t, " ") end)), L.show(pcall(function() local t = {} for q, c in utf8.codes(s, true) do t[#t + 1] = q .. ":" .. c end return table.concat(t, " ") end)))
end
case("utf8", function(i) local s = "añ日𐍈"; local t = {} for c in s:gmatch(utf8.charpattern) do t[#t + 1] = c end return #t, utf8.char(97, 241, 0x65E5, 0x10348) == s, utf8.char(), utf8.char(0x7FFFFFFF):byte(1, -1) end)
case("offset", function(i) local s, t = "añ日𐍈", {} for k = -5, 6 do t[#t + 1] = tostring(utf8.offset(s, k)) end return table.concat(t, " "), utf8.offset(s, 0, 4), utf8.offset(s, 1, #s + 1), select(2, pcall(utf8.offset, s, 1, 3)), select(2, pcall(utf8.offset, s, 1, 100)) end)
try(utf8.char, -1); try(utf8.char, 1 << 31); try(utf8.len, "abc", 5); try(utf8.len, "abc", 1, 9); try(utf8.codepoint, "abc", 4); try(utf8.codepoint, "abc", 1, 9); try(utf8.codes, 1); try(utf8.len); try(utf8.codepoint, "abc", 3, 2)
