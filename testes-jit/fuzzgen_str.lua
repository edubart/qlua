-- testes-jit/fuzzgen_str.lua SEED [N]: random program over the string
-- runtime (string library argument handling, pattern matching, string.format,
-- number-to-string conversion, concatenation, table.concat). Meant to be
-- compared against STOCK Lua ('fuzz.sh --gen str --stock'): every call goes
-- through pcall and every result (values and error messages) is printed.
-- Statements run inside functions called several times, so the JIT modes
-- compile them (direct calls 'string.byte(s, i)', method calls 's:sub(i)').
local seed, N = tonumber(arg[1]) or 1, tonumber(arg[2]) or 60
math.randomseed(seed)
local R = math.random
local function pick (t) return t[R(#t)] end
local out = {}
local function emit (s) out[#out + 1] = s end

-- subjects ---------------------------------------------------------------
local alpha = {"a", "b", "c", "x", "Z", "A", "0", "1", "9", " ", "\t", "\n",
  "(", ")", "[", "]", "%", ".", "-", "+", "*", "?", "^", "$", ",", "_",
  "\0", "\1", "\127", "\128", "\200", "\255", "\192", "\224", "\233"}
local function rstr (maxlen)
  local n = R(0, maxlen)
  local t = {}
  for i = 1, n do t[i] = pick(alpha) end
  return table.concat(t)
end
local function lit (s) return string.format("%q", s) end
local function subject ()
  local k = R(10)
  if k <= 6 then return lit(rstr(R(3) == 1 and 70 or 12))
  elseif k == 7 then return "S" .. R(6)          -- predefined subjects
  elseif k == 8 then return lit(pick{"", "a", "\0", "hello world", "  x  "})
  elseif k == 9 then return string.format("string.rep(%s, %d)", lit(rstr(4)), R(0, 3000))
  else return pick{"12", "3.5", "-0.0", "1e300", "0x10", "maxi", "mini", "2^53"}  -- numbers
  end
end

-- numeric/odd arguments ------------------------------------------------
local nums = {"0", "1", "-1", "2", "3", "5", "-3", "10", "100", "-100", "255",
  "256", "-256", "maxi", "mini", "maxi-1", "mini+1", "1.0", "2.0", "-1.0",
  "2.5", "-0.0", "0/0", "1/0", "-1/0", "2^53", "2^63", "-2^63", "1e100",
  "'3'", "' 2 '", "'0x3'", "'1e1'", "'2.0'", "'2.5'", "'x'", "nil", "true",
  "{}", "65", "97", "48", "0x7fffffff", "-0x80000000"}
local function num () return pick(nums) end
local function smallint () return pick{"0", "1", "2", "3", "-1", "-2", "4", "7", "40", "-40", "80"} end

-- patterns ---------------------------------------------------------------
local classes = {"a", "c", "d", "g", "l", "p", "s", "u", "w", "x",
  "A", "C", "D", "G", "L", "P", "S", "U", "W", "X", "z", "Z"}
local function setitem ()
  local k = R(6)
  if k == 1 then return "%" .. pick(classes)
  elseif k == 2 then return pick{"a", "b", "0", "x"} .. "-" .. pick{"z", "c", "9", "a"}
  elseif k == 3 then return "%" .. pick{"]", "-", "^", "%", "["}
  else return pick{"a", "b", "x", "1", " ", "-", "]", "^", ".", "\0", "\200", "%"}
  end
end
local function single ()
  local k = R(10)
  if k <= 3 then return "%" .. pick(classes)
  elseif k == 4 then return "."
  elseif k <= 6 then
    local t = {"["}
    if R(3) == 1 then t[#t + 1] = "^" end
    if R(5) == 1 then t[#t + 1] = "]" end
    for i = 1, R(0, 4) do t[#t + 1] = setitem() end
    if R(20) ~= 1 then t[#t + 1] = "]" end   -- sometimes malformed
    return table.concat(t)
  else
    local c = pick{"a", "b", "x", "1", " ", "Z", "\0", "\200", "-", "$", "^", "]"}
    return c
  end
end
local function pattern ()
  local t = {}
  local ncap, open = 0, 0
  if R(4) == 1 then t[#t + 1] = "^" end
  for i = 1, R(0, 5) do
    local k = R(14)
    if k <= 8 then
      t[#t + 1] = single() .. pick{"", "", "", "*", "+", "-", "?"}
    elseif k == 9 and open < 3 then t[#t + 1] = "("; open = open + 1; ncap = ncap + 1
    elseif k == 10 and open > 0 then t[#t + 1] = ")"; open = open - 1
    elseif k == 11 then t[#t + 1] = "()"; ncap = ncap + 1
    elseif k == 12 then t[#t + 1] = "%b" .. pick{"()", "ab", "[]", "xx"}
    elseif k == 13 then t[#t + 1] = "%f[" .. setitem() .. "]"
    else t[#t + 1] = "%" .. R(1, math.max(1, ncap + (R(4) == 1 and 1 or 0)))
    end
  end
  while open > 0 and R(8) ~= 1 do t[#t + 1] = ")"; open = open - 1 end
  if R(5) == 1 then t[#t + 1] = "$" end
  if R(40) == 1 then t[#t + 1] = "%" end
  return lit(table.concat(t))
end

local function repl ()
  local k = R(8)
  if k <= 3 then return lit(pick{"", "x", "%0", "<%1>", "%%", "%2%1", "[%0]", "%", "%9", "\0"})
  elseif k == 4 then return pick{"{a='A', b=false, x=1.5, [' ']='_'}", "{}", "RT"}
  elseif k == 5 then return "function (...) return (...) end"
  elseif k == 6 then return pick{"function (a, b) return b end", "function () return false end",
    "function (a) return #a end", "function (a) return {} end", "function (a) return a .. a end"}
  elseif k == 7 then return pick{"1", "2.5", "-0.0", "maxi"}
  else return pick{"nil", "true"}
  end
end

-- format -------------------------------------------------------------------
local function fmtspec ()
  local conv = pick{"d", "i", "x", "X", "o", "u", "c", "f", "e", "E", "g",
    "G", "a", "A", "s", "q", "%", "d", "d", "s", "g", "y"}
  local flags = ""
  for i = 1, R(0, 2) do flags = flags .. pick{"-", "+", " ", "#", "0"} end
  local w = R(3) == 1 and tostring(R(0, 30)) or ""
  local pr = R(3) == 1 and ("." .. R(0, 20)) or ""
  if R(4) > 1 then flags, w, pr = "", "", (R(3) == 1 and pr or "") end
  return "%" .. flags .. w .. pr .. conv
end
local fvals = {"0", "1", "-1", "maxi", "mini", "3.0", "-0.0", "0.1", "1/3",
  "1e15", "1e16", "1e100", "2^53", "2^63", "-2^63", "0/0", "1/0", "-1/0",
  "123456789012", "'12'", "'abc'", "'a\\0b'", "nil", "true", "65",
  "1e-300", "5e-324", "2^-1074", "-1.5", "255", "0.5", "100.25", "'0x10'",
  "maxi+0.0", "1e14+0.5", "99999999999999.5", "0.1+0.2", "3.14159265358979"}

-- formats that are computed without 'printf' (f_format, ljit_r_lib.c)
local function plainformat ()
  local sp, a = {}, {}
  for i = 1, R(1, 6) do
    local k = R(12)
    if k <= 6 then
      sp[i] = "%" .. pick{"", "", "", "0", "-"} .. pick{"", "", tostring(R(1, 25)), tostring(R(0, 99))} .. "d"
      a[i] = pick{tostring(R(-9, 9)), tostring(R(-2^31, 2^31)), tostring(R(0) >> R(0, 63)), "maxi", "mini"}
    elseif k <= 9 then
      sp[i] = "%s"
      a[i] = pick{lit(rstr(12)), "S1", "S3", "S5", "string.rep('r', " .. R(850, 1100) .. ")", pick(fvals)}
    elseif k == 10 then sp[i] = pick{"%%", "%%%d", "a%d", "\0%d"}; a[i] = "7"
    else sp[i] = fmtspec(); a[i] = pick(fvals)
    end
  end
  if R(15) == 1 then a[#a] = nil end
  return string.format("string.format(%s)", lit(table.concat(sp, pick{"", " ", "|"})) ..
                       (#a > 0 and ", " .. table.concat(a, ", ") or ""))
end

-- numbers to string -----------------------------------------------------
local function numexpr ()
  local k = R(4)
  if k == 1 then return pick(fvals)
  elseif k == 2 then return string.format("%d", R(-2^31, 2^31)) .. pick{"", ".0", "*1000003", "/7"}
  elseif k == 3 then return string.format("%.17g", (R() - 0.5) * 10 ^ R(-320, 310))
  else return string.format("%d*2^%d", R(-1000, 1000), R(-60, 70))
  end
end

-- table.concat arrays ----------------------------------------------------
local function arr ()
  local t = {}
  for i = 1, R(0, 12) do
    t[#t + 1] = pick{lit(rstr(5)), lit(rstr(5)), "1", "2.5", "-0.0", "maxi",
      "nil", "true", "{}", lit(string.rep("w", 300))}
  end
  return "{" .. table.concat(t, ", ") .. "}"
end

-- functions called without a C frame (ljit_r_lib.c): any count and any
-- type of arguments, metatables, sizes around the buffers' limits --------
local function libcall ()
  local function arg ()
    return pick{"'aBc'", "S1", "S2", "S5", "1", "-1", "0", "2", "3", "2.0", "1.5",
      "'2'", "3*5e-324", "nil", "true", "{}", "RT", "65", "255", "256"}
  end
  local function some (n)
    local a = {}
    for i = 1, n do a[i] = arg() end
    return table.concat(a, ", ")
  end
  local k = R(8)
  if k <= 3 then return string.format("string.%s(%s)", pick{"byte", "char", "lower", "upper"}, some(R(0, 4)))
  elseif k == 4 then return string.format("math.%s(%s)", pick{"min", "max"}, some(R(0, 4)))
  elseif k == 5 then return string.format("string.char(table.unpack(BYTES, 1, %d))", R(0, 1100))
  elseif k == 6 then
    return string.format("table.concat({string.rep('p', %d), string.rep('q', %d), S5}, %s)", R(0, 700), R(0, 700),
      pick{"','", "S1", "nil", "7", "true"})
  elseif k == 7 then return string.format("table.concat(setmetatable(%s, %s), ',')", arr(),
      pick{"nil", "{}", "{__len = function () return 2 end}", "{__index = function (_, i) return 'I' .. i end, __len = function () return 4 end}"})
  else return string.format("(%s):%s()", pick{"S1", "S2", "S3", "S6", "('Ab'):rep(20)", "('Ab'):rep(512)", "('Ab'):rep(513)"}, pick{"lower", "upper"})
  end
end

-- statements -------------------------------------------------------------
local function stmt ()
  local k = R(31)
  local s, n = subject(), num()
  if k == 1 then return string.format("string.byte(%s, %s, %s)", s, n, num())
  elseif k == 2 then return string.format("string.byte(%s, %s)", s, n)
  elseif k == 3 then return string.format("(%s):byte(%s)", s, smallint())
  elseif k == 4 then return string.format("string.sub(%s, %s, %s)", s, n, num())
  elseif k == 5 then return string.format("(%s):sub(%s%s)", s, smallint(), R(2) == 1 and "" or ", " .. smallint())
  elseif k == 6 then
    local a = {}
    for i = 1, R(0, 20) do a[i] = R(3) == 1 and num() or tostring(R(0, 255)) end
    return "string.char(" .. table.concat(a, ", ") .. ")"
  elseif k == 7 then return string.format("string.char(%s)", R(2) == 1 and n or tostring(R(-2, 257)))
  elseif k == 8 then return string.format("string.%s(%s)", pick{"upper", "lower", "len", "reverse"}, s)
  elseif k == 9 then return string.format("string.rep(%s, %s%s)", s, pick{"0", "1", "2", "3", "-1", "2.0", "'2'", "2.5", "nil"},
      R(2) == 1 and "" or ", " .. pick{"','", "''", "'\\0'", "1", "{}"})
  elseif k <= 12 then return string.format("string.find(%s, %s%s)", s, pattern(),
      R(2) == 1 and "" or ", " .. smallint() .. (R(3) == 1 and ", true" or ""))
  elseif k <= 14 then return string.format("string.match(%s, %s%s)", s, pattern(), R(2) == 1 and "" or ", " .. smallint())
  elseif k == 15 then return string.format("GM(%s, %s%s)", s, pattern(), R(2) == 1 and "" or ", " .. smallint())
  elseif k <= 17 then return string.format("string.gsub(%s, %s, %s%s)", s, pattern(), repl(),
      R(3) == 1 and ", " .. pick{"0", "1", "2", "-1", "2.0", "'1'", "2.5"} or "")
  elseif k <= 19 then
    local a, sp = {}, {}
    for i = 1, R(1, 3) do sp[i] = fmtspec(); a[i] = pick(fvals) end
    return string.format("string.format(%s, %s)", lit(table.concat(sp, pick{"", " ", "|"})), table.concat(a, ", "))
  elseif k == 20 then
    local e = numexpr()
    return string.format("tostring(%s), (%s) .. '', %s .. 1, string.format('%%s', %s)", e, e, e, e)
  elseif k == 21 then return string.format("table.concat(%s%s)", arr(),
      R(2) == 1 and "" or ", " .. pick{"','", "''", "'--'", "1", "nil"} .. (R(2) == 1 and "" or ", " .. smallint() .. ", " .. smallint()))
  elseif k == 22 and R(3) > 1 then  -- results of about 40 bytes, empty operands, numbers
    local t, left = {}, R(36, 43)
    for i = 1, R(2, 5) do
      local l = pick{0, 1, 3, 4, 7, 8, 9, 16, 17, left, left}
      if l > left then l = left end
      left = left - l
      t[i] = R(9) == 1 and pick(fvals) or string.format("string.rep(%s, %d)", lit(pick{"a", "z", "\0"}), l)
    end
    return (table.concat(t, " .. "))
  elseif k == 22 then return string.format("%s .. %s .. %s", pick(fvals), s, pick{"1", "2.0", "'x'", "-0.0", "maxi"})
  elseif k == 23 then  -- the locale changes while a match is in progress
    return string.format("string.gsub(%s, %s, LOC)", s, pattern())
  elseif k >= 28 then return plainformat()
  elseif k >= 26 then return libcall()
  elseif k == 24 then
    return string.format("GML(%s, %s)", s, pattern())
  else return string.format("tonumber(%s), tostring(%s)", pick{"'1.5'", "'1,5'", "' 0x1p4 '", "'1e2'", "'.5'", "'5.'"}, numexpr())
  end
end

emit([[
local maxi, mini = math.maxinteger, math.mininteger
local S1, S2, S3 = string.rep("ab", 40), string.rep("a1 B2,", 500), "x\0y\0z"
local S4, S5, S6 = string.rep("\0", 70), "((a)(b)[c])", string.rep("Hello World ", 100)
local BYTES = {} for i = 1, 1100 do BYTES[i] = i % 256 end
local RT = setmetatable({}, {__index = function (t, k) return #k > 1 and k:upper() or nil end})
local function Q (v)
  if type(v) == "string" then
    if #v > 200 then return string.format("<%d:%q..%q>", #v, v:sub(1, 40), v:sub(-40)) end
    return string.format("%q", v)
  elseif type(v) == "number" then return math.type(v) .. ":" .. string.format("%q", v)
  else return type(v) .. ":" .. tostring(type(v) ~= "table" and type(v) ~= "function" and v or "")
  end
end
local function P (id, ok, ...)
  local t = {id, tostring(ok)}
  for i = 1, select("#", ...) do t[#t + 1] = Q((select(i, ...))) end
  print(table.concat(t, " "))
end
local function GM (s, p, i)
  local t, n = {}, 0
  for a, b, c in string.gmatch(s, p, i) do
    n = n + 1
    if n > 200 then break end
    t[#t + 1] = Q(a) .. "," .. Q(b) .. "," .. Q(c)
  end
  return table.concat(t, ";")
end
]])
emit([[
local LOCS = {"C", "pt_BR.iso88591", "en_US.utf8", "pt_BR.utf8", "en_US.iso88591"}
local nloc = 0
local function LOC (...)   -- gsub replacement that switches locales
  nloc = nloc + 1
  os.setlocale(LOCS[nloc % #LOCS + 1], nloc % 2 == 0 and "ctype" or "all")
  return "<" .. tostring((...)) .. ">"
end
local function GML (s, p)
  local t, n = {}, 0
  for a in string.gmatch(s, p) do
    n = n + 1
    if n > 200 then break end
    LOC(a); t[#t + 1] = Q(a)
  end
  os.setlocale(LOCS[1]); nloc = 0
  return table.concat(t, ";")
end
]])
if R(3) == 1 then
  emit(string.format("os.setlocale(%q)", pick{"pt_BR.iso88591", "en_US.utf8", "pt_BR.utf8", "en_US.iso88591"}))
end
for i = 1, N do
  local st = stmt()
  if R(2) == 1 then   -- tail call
    emit(string.format("local function f%d () return %s end", i, st))
  else                -- non-tail call (different error-message names)
    emit(string.format("local function f%d () local r = table.pack(%s); return table.unpack(r, 1, r.n) end", i, st))
  end
  emit(string.format("for _ = 1, 3 do P(%d, pcall(f%d)) end", i, i))
end
print(table.concat(out, "\n"))
