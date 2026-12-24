-- Random programs for values that a loop finds again in every turn: fields,
-- items with a fixed key and upvalues, through tables and methods, with stores
-- of all kinds that may change them.   lua fuzzgen_fixed.lua SEED > prog.lua
math.randomseed(tonumber(arg[1]))
local R = math.random
local function pick(t) return t[R(#t)] end
local function w(s) io.write(s, "\n") end
local function maybe(n, s) return R(n) == 1 and s or "" end
w[[
local function show(v)
  return math.type(v) == "float" and string.format("%.14g", v) or type(v) == "table" and "table" or type(v) == "function" and "function" or tostring(v)
end
local function cut(x) if x ~= x or x > 1e9 or x < -1e9 then return x ~= x and 0.5 or x % 1000 end return x end
local N = 9
local function row(k) local t = {}; for i = 1, 6 do t[i] = i % 3 == 0 and i * k or i * k + 0.5 end return t end
local function ints(k) local t = {}; for i = 1, 6 do t[i] = i * k end return t end
local A, B = {}, {}
A.__index = A; B.__index = B
A.base = 3; B.base = 4.5; A.lim = 5; B.lim = 7; A.tab = row(1); B.tab = ints(2)
function A.at(o, i) return o.r[i] end
function A.dt(o) return o.f * 0.5 end
function A.get(o, k) return o.sub.r[k] + o.n end
function A.set(o, i, v) o.r[i] = v end
function A.setf(o, v) o.f = v end
function A.addf(o, v) o.f = cut(o.f + v) end
function A.setn(o, v) o.n = v end
function A.grid(o, j, i) return o.m[j][i] end
function A.new(o, t) o.sub = t end
for k, v in pairs(A) do if type(v) == "function" then B[k] = v end end
function B.dt(o) return o.f * 0.25 + o.base end
local function obj(k, C)
  return setmetatable({f = k + 0.25, n = k, r = row(k), q = ints(k), m = {row(1), row(2), ints(3)},
                       sub = {f = 1.5 * k, n = 2 * k, r = row(k + 1), m = {ints(1), row(4)}}}, C)
end
local UF, UN, UT, UO
local floor, S = math.floor, 'abcdefghijkl'
local function put(t, k, v) t[k] = v end
local function putf(t, v) t.f = v end
local function putr(t, v) t.r = v end
local function upf(v) UF = v end
local function upn(v) UN = v end
local function upt(v) UT = v end
local function item(t, i) return t[i] end
local function sum2(t, i, c) return t[i] * c + t[i + 1] end
]]
local depth
local function O() return pick{"o", "o", "o", "p", "o.sub", "UO", "G"} end
local function OO() return pick{"o", "o", "p", "UO", "G"} end
local function T() return pick{"r", "r", "r", "q", "o.r", "o.r", "o.q", "p.r", "o.sub.r", "UT", "o.m[2]", "o.m[j]", "GT", OO() .. ".tab"} end
local function K() return pick{"j", "j", "j + 1", "j - 1", "1", "2", "3", "k", "o.n % 5 + 1"} end
local function I() return pick{"i % 6 + 1", "i % 6 + 1", "i"} end
local function fixed()  -- a value that is mostly the same in all turns
  return pick{O() .. ".f", O() .. ".f", O() .. ".n", O() .. ".n", T() .. "[" .. K() .. "]", T() .. "[" .. K() .. "]",
    T() .. "[" .. K() .. "]", OO() .. ".base", OO() .. ".lim", "UF", "UN", "GF", "GN", "o:at(" .. K() .. ")", "o:dt()", "p:dt()",
    "o:get(j)", "item(" .. T() .. ", " .. K() .. ")", "sum2(" .. T() .. ", j, o.f)", "o:grid(2, " .. K() .. ")",
    "o.m[" .. pick{"1", "2", "j"} .. "][" .. K() .. "]", "o.sub.m[1][" .. K() .. "]"}
end
local function lib()  -- functions of the library that regions run
  return pick{"math.floor(" .. fixed() .. ")", "floor(x)", "math.abs(" .. fixed() .. " - 3)", "math.sqrt(i)", "math.max(" .. fixed() .. ", " .. fixed() .. ")",
    "math.min(x, 3, " .. fixed() .. ")", "S:byte(" .. pick{"i", "j"} .. ")", "#S:sub(j, i)", "string.byte(S, j)", "#" .. T(), "(math.type(" .. fixed() .. ") == 'float' and 1 or 2)",
    "(type(" .. fixed() .. ") == 'number' and 3 or 1)", "math.floor(i / 2)", "select('#', x, y)",
    "(rawequal(" .. fixed() .. ", " .. fixed() .. ") and 1 or 2)", "tonumber(" .. fixed() .. ")", "(getmetatable(" .. O() .. ") == A and 1 or 2)"}
end
local function num() return pick{lib(), fixed(), fixed(), fixed(), "x", "y", "i", "0.5", "2", T() .. "[" .. I() .. "]"} end
local function expr() return pick{num() .. " + " .. num(), num() .. " * " .. num(), num() .. " - " .. num(), num(),
                                  num() .. " * " .. num() .. " + " .. num()} end
local function V() return pick{expr(), "cut(" .. expr() .. ")", "1", "2.5", "i", "x"} end
local function tab() return pick{T(), "ints(2)", "p.q", "r", "B.tab"} end
local function acc()  -- a field that each turn changes
  local f = O() .. pick{".f", ".f", ".n"}
  return f .. " = cut(" .. f .. " + " .. num() .. ")" .. maybe(3, " x = cut(x + " .. f .. ")")
end
local function store()
  return pick{O() .. ".f = " .. V(), O() .. ".n = " .. pick{"1", "2", "i", "3"}, T() .. "[" .. K() .. "] = " .. V(),
    T() .. "[" .. K() .. "] = " .. V(), T() .. "[" .. I() .. "] = " .. V(), "o:set(" .. K() .. ", " .. V() .. ")", "o:setf(" .. V() .. ")",
    "o:setn(" .. pick{"1", "4"} .. ")", "put(" .. T() .. ", " .. K() .. ", " .. V() .. ")", "putf(" .. O() .. ", " .. V() .. ")",
    "table.insert(" .. T() .. ", " .. V() .. ") table.remove(" .. T() .. ")",
    "UF = " .. V(), "UN = i % 4", "upf(" .. V() .. ")", "upn(i)", "GF = " .. V(), "GN = " .. V(),
    acc(), acc(), acc(), "o:addf(" .. num() .. ")", "p:addf(1)",
    "local a, b = " .. fixed() .. ", " .. fixed() .. " " .. T() .. "[" .. K() .. "], " .. T() .. "[" .. K() .. "] = b, a"}
end
local function bad()  -- changes that are not of numbers
  return pick{"o.r = " .. tab(), "p.r = " .. tab(), "o.sub = p", "o.sub.r = " .. tab(), "o:new(p)", "UT = " .. tab(), "upt(" .. tab() .. ")",
    "o.m[2] = " .. tab(), "o.m[j] = " .. tab(), "put(o.m, " .. K() .. ", " .. tab() .. ")", "GT = " .. tab(), "G = p", "UO = o", "o, p = p, o",
    "r = " .. tab(), "r, q = q, r", "j = j % 3 + 1", "k = i % 4 + 1", "A.__index = B", "setmetatable(o, B)", "setmetatable(p, A)",
    "A.base = " .. V(), "B.lim = 2.5", "o.base = 6", "o.base = nil", "o.tab = " .. tab(), "A.tab = " .. tab(), "table.insert(" .. T() .. ", 1.5)",
    "table.insert(o.m, 2, " .. tab() .. ")", "table.remove(" .. T() .. ")", "table.remove(o.m, 1)", "rawset(o, 'f', 9)", "rawset(o.r, j, 7)",
    "o['f'] = 3", "o[name] = 2.25", "o[name] = 2", T() .. "[" .. K() .. "] = " .. pick{"nil", "'5'", "false", "{}"}, "o.f = " .. pick{"nil", "'3'", "4"},
    "debug.setlocal(1, 1, p)", "debug.setupvalue(upf, 1, 8)", "swap()", "A.dt = B.dt", "o.at = B.dt", "collectgarbage('step')",
    T() .. "[#" .. T() .. " + 1] = " .. V(), "o.sub.m[1] = " .. tab()}
end
local function hot()  -- the same kind of value, in many turns
  return pick{"o.r, o.q = o.q, o.r", "o.r, o.sub.r = o.sub.r, o.r", "o.m[1], o.m[2] = o.m[2], o.m[1]", "o.m[j], o.m[3] = o.m[3], o.m[j]",
    "A.tab, B.tab = B.tab, A.tab", "A.base, B.base = B.base, A.base", "A.lim = i", "UT, GT = GT, UT", "UO, G = G, UO", "swap()",
    "r, q = q, r", "o, p = p, o", "p.r, o.r = o.r, p.r", "putr(o, q)", "putr(" .. O() .. ", " .. T() .. ")", "put(o.m, j, " .. T() .. ")",
    "o.sub.m[1] = " .. T(), "j = i % 3 + 1", "k = i % 4 + 1", "upt(GT)", "o:new(o.sub)", "A.__index, B.__index = B.__index, A.__index",
    "o.f, p.f = p.f, o.f", "UF, GF = GF, UF"}
end
local function cond() return pick{"i % 2 == 0", "i % 3 == 1", "i > j", "x > 2", "i == at", "i ~= at", fixed() .. " > 2"} end
local function stat(n)
  local r = R(24)
  if r <= 5 then return "x = cut(x + " .. expr() .. ")"
  elseif r <= 7 then return "y = " .. pick{fixed(), fixed(), "cut(" .. expr() .. ")", "x"}
  elseif r == 8 then return "local a = " .. fixed() .. " x = cut(x + a) a = a + 1 x = cut(x - a * " .. fixed() .. ")"
  elseif r == 9 then return "y = " .. fixed() .. " " .. store() .. " x = cut(x + y)"
  elseif r == 10 then return pick{"r", "q", "t"} .. " = " .. T() .. " x = cut(x + " .. pick{"r", "q", "t"} .. "[" .. K() .. "])"
  elseif r == 11 then return "local a = o.sub x = cut(x + a.f + a.r[" .. K() .. "])" .. maybe(3, " a.f = " .. V())
  elseif r <= 14 and n > 0 then
    return "if " .. cond() .. " then " .. stat(n - 1) .. pick{"", " else " .. stat(n - 1), " else " .. stat(n - 1)} .. " end"
  elseif r <= 16 then return store()
  elseif r == 17 then return "if late and i == at then " .. bad() .. " end"
  elseif r == 18 then return "if late and i >= at then " .. bad() .. " end"
  elseif r == 19 then return "if " .. cond() .. " then " .. pick{"break", "goto cont", bad()} .. " end"
  elseif r == 21 then return "if " .. cond() .. " then " .. hot() .. " end"
  elseif r == 22 then return hot()
  elseif r == 23 then  -- more values than registers
    local e = fixed()
    for _ = 1, 9 do e = e .. pick{" + ", " + ", " - "} .. pick{fixed(), fixed(), lib()} end
    return "x = cut(x + " .. e .. ")"
  else return maybe(2, "if x > 1e8 then ") == "" and "x = cut(x + " .. fixed() .. ")" or "if x > 1e8 then x = 1 end"
  end
end
w("local late, swap = false")
for f = 1, 3 do
  w("local function f" .. f .. "(o, p, at, name, k)")
  w("  local x, y, j, r, q, t = " .. pick{"0", "0.5"} .. ", " .. pick{"0", "1.5"} .. ", 2, o.r, p.q, p.r")
  w("  for n = 1, 3 do j = n")
  for _ = 1, R(2) do
    local h = R(5)
    w("    " .. (h <= 2 and "for i = 1, N do" or h == 3 and "for i = N, 1, -1 do" or h == 4 and "for i, e in ipairs(o.q) do" or "local i = 0 while i < N do i = i + 1"))
    for _ = 1, R(1, 4) do w("      do " .. stat(2) .. " end") end
    w("      ::cont:: end")
  end
  w("  x = cut(x + y)")
  w("  end")
  w("  return x, y, j, r[1], q[2], t[1], o.f, p.f, o.n")
  w("end")
end
w[[
swap = function () UO, G = G, UO end
local function dump(o)
  local s = {show(o.f), show(o.n), show(o.base)}
  for _, t in ipairs{o.r, o.q, type(o.sub) == "table" and o.sub.r or {}} do
    if type(t) == "table" then for i = 0, 8 do s[#s + 1] = show(rawget(t, i)) end end end
  return table.concat(s, " ")
end
for c = 1, 90 do
  late = c > 45 or c % 11 == 0
  for n, f in ipairs{f1, f2, f3} do
    A.__index = A; A.base = 3; B.lim = 7; A.tab = row(1); B.tab = ints(2); A.dt = function (o) return o.f * 0.5 end
    local o, p = obj(c % 4 + 1, A), obj(2, c % 3 == 0 and B or A)
    if late and c % 5 == 0 then p = o elseif late and c % 7 == 0 then p.r = o.r elseif late and c % 8 == 0 then o.sub = p end
    if late and c % 6 == 0 then o.f = 3 o.r[2] = 4 end
    UF, UN, UT, UO = 1.25, 3, p.r, c % 4 == 0 and o or p
    G, GT, GF, GN = p, o.q, 0.75, 2
    local r = table.pack(pcall(f, o, p, c % 9 + 1, "f", c % 3 + 1))
    if not r[1] then r = {n = 2, "error", (tostring(r[2]):gsub("0x%x+", ""))} end
    for i = 1, r.n do r[i] = show(r[i]) end
    print(c, n, table.concat(r, " "), dump(o), dump(p), show(UF), show(UN), show(GF), show(GN))
  end
end
]]
