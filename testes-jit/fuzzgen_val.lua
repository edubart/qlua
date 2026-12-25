-- fuzzgen_val.lua SEED: loops of numbers, arrays, fields and upvalues without
-- calls (ljit_r_val.h), nested, with breaks, returns, sums that change their
-- type, many live values, and now and then an item or field of another type;
-- booleans, strings, functions and nil that are moved, compared and tested.
-- Half of them call library functions, too; some have integers in variables of floats;
-- with CALLS (fuzzgen_vcall.lua) also calls of small Lua functions
local seed, R, pick, w, finish, chance, percent = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
w [[
math.randomseed(7)
local function show (v, d)
  if type(v) == "table" then
    if d > 2 then return "T" end
    local s = {}
    for i = 1, 12 do s[i] = show(rawget(v, i), d + 1) end
    for _, k in ipairs{"x", "y", "n", "p", "q"} do s[#s + 1] = k .. "=" .. show(rawget(v, k), d + 1) end
    for _, k in ipairs{"on", "off", "z", "none"} do if rawget(v, k) ~= nil then s[#s + 1] = k .. "=" .. show(v[k], d + 1) end end
    return "{" .. table.concat(s, " ") .. "}"
  end
  if type(v) == "function" then return "function" end
  return math.type(v) == "float" and ("%.14g"):format(v) .. "f" or tostring(v)
end
local function out (...) local t = table.pack(...); for i = 1, t.n do t[i] = show(t[i], 0) end
  print(table.concat(t, " ")) end
local function ints (n) local t = {} for i = 1, n do t[i] = (i * 7) % 11 + 1 end return t end
local function flts (n) local t = {} for i = 1, n do t[i] = i * 0.75 end return t end
local function obj (i) return {x = i * 1.5, y = i, n = 3, p = 0.5} end
local function objs (n) local t = {} for i = 1, n do t[i] = obj(i) end return t end
local function bools (n) local t = {} for i = 1, n do t[i] = i % 3 == 0 end return t end
local function strs (n) local t = {} for i = 1, n do t[i] = i % 5 == 4 and ("long"):rep(20) or "n" .. i % 4 end return t end
local function mat (n) local t = {} for i = 1, n do t[i] = flts(n) end return t end
]]
if CALLS then w [[
local C = {} C.__index = C
local D = setmetatable({}, C) D.__index = D
local CL, plain = C, obj
function obj (i) return setmetatable(plain(i), CL) end
function C:get (i) return self.y + i end
function C:area (x) if x > self.x then return x end return self.x * self.p + x end
function C:set (i, x) self.x = x if i > 5 then self.y = i end return self end
function C:both (i, x) return self:get(i), self:area(x) end
function D:get (i) return i - self.n end
local function num (a) return type(a) == "table" and a.x or a end
function C.__add (a, b) return a.x + b.y end
function C.__sub (a, b) if b == 3 then return a.y end return a.x end
function C.__mul (a, b) return num(a) * num(b) end
function C.__div (a, b) return a / b.x end
function C.__unm (a) return -a.x end
function C.__lt (a, b) return a.x < b.x end
function C.__le (a, b) if a.x > b.x then return nil end return a.y end
function C.__eq (a, b) return a.y == b.y end
for k, f in pairs(C) do if k:find "__" and k ~= "__index" then D[k] = f end end
D.__add = function (a, b) return a.y, b end
D.__eq = nil
local W = setmetatable({v = 2, k = 1}, {__index = function (t, i) if i == "p" then return t.v end return t.k end,
  __newindex = function (t, i, x) t.k = x if i == "q" then return x end t.v = t.v + 1 end})
local closing = nil
local function up (n, i) i = i + 1 if i <= n then return i, i * 0.5 end end
local function down (t, i) if i > 1 then return i - 1, t[i - 1] end return nil end
local function items (t, i) i = i + 1 local v = t[i] if v then return i, v end end
local function cond (n, i) return i < n and i + 1 or nil end
local function tail (n, i) return up(n, i + 1) end
local function count (n) local i = 0 return function () i = i + 1 if i <= n then return i end end end
local function range (n) return up, n, 0, closing end
]] end
-- small functions: 'i' and 'j' are integers, 'x' and 'y' floats
local function callees (f)
  local function I () return pick{"i", "j", "i + j", "i - j", "i * 3", "(i & 7) + j", "u", R(-3, 9), "#G", "i // 2"} end
  local function F () return pick{"x", "y", "x + y", "x * y", "x - 0.5", "y / 2", "v", "x * 0.25", "G[(" .. pick{"3", "4"} .. ")]", "1.5"} end
  local function C () return pick{I() .. pick{" < ", " == ", " <= ", " ~= "} .. I(), F() .. pick{" < ", " > "} .. F(), "i % 2 == 0", "not (x > y)"} end
  local function body (r, n)
    for _ = 1, R(0, 2) do
      w(pick{"if " .. C() .. " then return " .. r() .. " end", "i = " .. I(), "x = " .. F(), "if " .. C() .. " then j = " .. I() .. " end",
        "local z = " .. F() .. "; y = z + x", "u = u + 1", "v = v * 0.5 + x", "G[3] = " .. F(), "local a, b = i, x; y = b; j = a",
        "for q = 1, " .. pick{"3", "j & 3", "n"} .. " do x = x + G[q] end", "while i > 20 do i = i // 2 end"})
    end
    if n then w("return " .. r()) end
    w "end"
  end
  w("local ci, cf, cp, ct, cn, cm, cv, cw, cl" .. f)
  w "do local u, v, G, n = 3, 0.5, flts(9), 3"
  w "function ci (i, j, x, y)"; body(I, true)
  w "function cf (x, y, i, j)"; body(F, true)
  w "function cp (i, j, x, y)"
  if chance(2) then w "local r = false for q = i, j do r = not r end if y > x then r = true end return r end"
  else body(function () return pick{"true", "false", C(), "nil", C() .. " and " .. C()} end, not chance(4)) end
  w "function ct (i, j, x, y)"; body(function () return I() .. ", " .. F() end, true)
  w "function cn (i, j, x, y)"; body(function () return pick{"ci(i, j, x, y)", "ci(j, i, y, x)", "ci(i, 1, x, x) + 1", I()} end, true)
  w "function cm (x, y, i, j)"; body(function () return pick{"cf(x, y, i, j)", "cf(y, x, j, i) * 2", "cp(i, j, x, y) and x or y"} end, true)
  w("function cv (" .. pick{"", "i, ", "i, j, "} .. "...) " .. pick{"local a, b = ... if b then return b end return a or 1",
    "return ct(...)", "return ci(...) + 1", "return ...", "return (...)", "return cw(2, ...)", "for q = 1, 2 do u = u + q end return ct(...)"} .. " end")
  w("function cw (i, ...) " .. pick{"if i > 3 then return ... end return i, ...", "local a, b, c = ... return i, b, a", "return ..., i",
    "u = u + i return ci(...)", "G[2] = v return i, ..."} .. " end")
  w("function cl" .. f .. " (k) u = u + k; if k == 3 then G = flts(2) elseif k == 4 then ci = cn; cn = function (i) return i end elseif k == 5 then v = 7 elseif k == 6 then cf = function (x) return x * 2 end elseif k == 7 then cp = function () return 0 end end return u, v end")
  w "end"
end
local nl = 0                       -- names of loop variables
local function gen (f)
  if CALLS then callees(f) end
  local NI, NF = R(1, percent(20) and 9 or 4), R(1, percent(20) and 10 or 4)
  local idx = {"i1"}               -- integers in scope that are indices
  local depth, lines = 0, 0
  local lib = chance(2)
  local function I () return percent(40) and idx[R(#idx)] or "i" .. R(NI) end
  local function F () return "f" .. R(NF) end
  local function key ()
    local i = idx[#idx]
    if #idx == 1 or percent(15) then return "(" .. I() .. " & 7) + 1" end
    if percent(20) then i = idx[R(2, #idx)] end
    return pick{i, i, i, i .. " + 1", i .. " - 1", "k + " .. i, "9 - " .. i, i .. " + 2", "3"}
  end
  local iexp, fexp, args
  local function ilib ()
    local e = {I(), I(), "A[" .. key() .. "]", "(" .. I() .. " * 3)"}
    return pick{("math.%s(%s, %s)"):format(pick{"min", "max"}, pick(e), pick(e)),
      ("math.%s(%s, %s, %d)"):format(pick{"min", "max"}, pick(e), pick(e), R(-5, 9)),
      ("math.min(%s, math.max(%s, %s))"):format(pick(e), pick(e), pick(e)),
      ("math.abs(%s)"):format(pick(e)), ("math.%s(%s)"):format(pick{"floor", "ceil"}, pick(e)),
      ("math.%s(%s)"):format(pick{"floor", "ceil"}, fexp()), ("math.floor(%s / %s)"):format(I(), I()),
      ("math.tointeger(%s)"):format(pick(e)),
      ("math.random(%s)"):format(pick{"9", "n", "2, 7", "-3, n", "math.abs(" .. I() .. " % 9) + 1"}),
      ("math.fmod(%s, %s)"):format(pick(e), pick{"7", "-3", "n", "(" .. I() .. " | 1)"})}
  end
  local function flib ()
    local a, b = pick{F(), F(), fexp(), "G[" .. key() .. "]"}, pick{F(), F(), "1.5", "2.0", "0.0", "-3", I(), "G[" .. key() .. "]"}
    return pick{("(%s) %% (%s)"):format(a, b), ("(%s) // (%s)"):format(a, b), ("(%s) ^ (%s)"):format(a, b),
      ("(%s) ^ %s"):format(a, pick{"2", "0.5", "3", "-1"}), ("math.sqrt(math.abs(%s))"):format(a), ("math.sqrt(%s)"):format(I()),
      ("math.%s(%s, %s)"):format(pick{"min", "max"}, a, F()), ("math.max(%s, 1.5, %s)"):format(F(), F()),
      ("math.%s(%s)"):format(pick{"sin", "cos", "tan", "exp", "log", "atan", "asin", "acos", "abs", "deg", "rad", "tonumber"}, pick{a, I()}):gsub("math.tonumber", "tonumber"),
      "math.random()", ("math.fmod(%s, %s)"):format(a, b),
      ("math.log(%s, %s)"):format(a, pick{"2", "10", "3.5", b}), ("math.atan(%s, %s)"):format(a, b),
      ("math.exp(math.sin(%s) + %s * 0.125) - %s"):format(F(), F(), F())}
  end
  function iexp ()
    if CALLS and chance(3) then return pick{"ci(", "cn("} .. args(true) .. ")" end
    if lib and chance(4) then return ilib() end
    local k = R(17)
    if k <= 4 then return ("%s %s %s"):format(I(), pick{"+", "-", "*", "&", "|", "~"}, I())
    elseif k == 5 then return ("%s %s %d"):format(I(), pick{"+", "-", "*", "%", "//", "&", "|", "~"}, R(9))
    elseif k == 6 then return ("%s %s %s"):format(I(), pick{"//", "%"}, pick{"n", "k", "(" .. I() .. " | 1)", "8", "16"})
    elseif k == 7 then return ("%s %s %d"):format(I(), pick{"<<", ">>"}, R(0, 5))
    elseif k == 8 then return "-" .. I()
    elseif k <= 11 then return "A[" .. key() .. "]"
    elseif k == 12 then return pick{"#A", "#G", "n", "k", "UI"}
    elseif k == 13 then return pick{"o.y", "o.n", "T.y"}
    elseif k == 14 then return "O[" .. key() .. "].y"
    elseif k == 15 then return R(9) .. " - " .. I()
    elseif k == 16 then return tostring(R(-3, 99))
    else return "(" .. I() .. " + " .. I() .. ") * 3 - " .. R(5) end
  end
  function fexp ()
    if CALLS and chance(3) then return pick{"cf(", "cm("} .. args() .. ")" end
    if CALLS and chance(12) then
      local a, b = pick{"o", "O[" .. key() .. "]"}, pick{"o", "O[" .. key() .. "]", "O[5]"}
      return pick{"(" .. a .. " + " .. b .. ")", "(" .. a .. " - " .. pick{b, "3", I(), "0.5"} .. ")", "(" .. F() .. " / " .. b .. ")",
        "(" .. F() .. " * " .. b .. ")", "(2 / " .. b .. ")", "-" .. a, "W.p", "W.none"}
    end
    if lib and chance(4) then return flib() end
    local k = R(17)
    if k <= 4 then return ("%s %s %s"):format(F(), pick{"+", "-", "*", "/"}, F())
    elseif k == 5 then return ("%s %s %s"):format(F(), pick{"+", "-", "*", "/"}, pick{"0.5", "2", "3", "1.25", "k", I()})
    elseif k == 6 then return ("%s %s %s"):format(pick{"1", "2.5", I()}, pick{"-", "/", "+", "*"}, F())
    elseif k == 7 then return "-" .. F()
    elseif k <= 10 then return "G[" .. key() .. "]"
    elseif k == 11 then return pick{"o.x", "o.p", "T.x", "UF", "T.o.x"}
    elseif k == 12 then return "O[" .. key() .. "].x"
    elseif k == 13 then return "M[" .. key() .. "][" .. key() .. "]"
    elseif k == 14 then return ("G[%s] * %s + H[%s]"):format(key(), F(), key())
    elseif k == 15 then return I() .. " / 4"
    elseif k == 16 then return F() .. "^2"
    else return pick{"1.5", "0.0", "-2.25", F()} end
  end
  function args (int)
    local a, b, c, d = I(), pick{I(), "2"}, F(), pick{F(), "0.5"}
    return table.concat(int and {a, b, c, d} or {c, d, a, b}, ", ", 1, percent(3) and 3 or 4)
  end
  local function cond ()
    if CALLS and chance(3) then return pick{"", "not "} .. "cp(" .. args(true) .. ")" end
    if CALLS and chance(8) then
      return pick{"o", "O[" .. key() .. "]"} .. pick{" < ", " > ", " <= ", " >= ", " == ", " ~= "} .. pick{"o", "O[" .. key() .. "]", "O[5]"}
    end
    return pick{I() .. pick{" < ", " <= ", " == ", " ~= ", " > "} .. I(), I() .. pick{" < ", " >= ", " == ", " > "} .. R(9),
      F() .. pick{" < ", " <= ", " == ", " > "} .. F(), F() .. pick{" < ", " >= ", " > "} .. pick{"1", "0.5", "3"},
      "G[" .. key() .. "] > " .. F(), I() .. " % 2 == 0", "A[" .. key() .. "] ~= " .. R(9)}
  end
  local others = percent(60)       -- values that are no numbers
  local function B () return "b" .. R(2) end
  local function S () return "t" .. R(2) end
  local function bexp ()
    return pick{B(), "not " .. B(), "true", "false", "B[" .. key() .. "]", cond(), S() .. " == 'n2'",
      "o.on", "o.off", "UB", "not o.none", B() .. " == " .. B(), "o.g == show", S() .. " == nil", "o.none == UN",
      B() .. " and " .. cond(), B() .. " or " .. B(), "o.z", "not UN", "UG ~= show"}
  end
  local function sexp ()
    return pick{S(), "'n1'", "'n2'", "S[" .. key() .. "]", "o.name", "US", "o.g", "UG", "o",
      "(" .. B() .. " and 'n1' or 'n2')", "UN", "nil", "O[" .. key() .. "]", F(), I()}
  end
  local function test ()
    return percent(70) and pick{B(), "not " .. B(), "B[" .. key() .. "]", S() .. " == 'n2'", S() .. " ~= " .. S(), "t1 == t2", "o.none == UN",
      "o.on", "o.off", "UB", "o.none == nil", "o.z", S(), "US == S[" .. key() .. "]", "UN", F(), "A",
      I() .. " == nil", "UG == show"} or cond()
  end
  local either = percent(40)       -- integers in variables of floats
  local block
  local function stat ()
    if either and chance(7) then
      w(F() .. " = " .. pick{"0", "0", "1", "-2", I(), iexp()})
    end
    if others and percent(35) then
      lines = lines + 1
      local k = R(9)
      if k <= 2 then w(B() .. " = " .. bexp())
      elseif k == 3 then w(S() .. " = " .. sexp())
      elseif k == 4 then w("B[" .. key() .. "] = " .. bexp())
      elseif k == 5 then w(pick{"o.on = ", "o.off = ", "UB = "} .. bexp())
      elseif k == 6 then w("c = " .. B() .. " and c + 1 or c")
      elseif k == 7 and percent(50) then w("if " .. test() .. " then break end")
      elseif depth < 4 then
        depth = depth + 1; w("if " .. test() .. " then"); block(3)
        if chance(2) then w("else"); block(3) end
        w("end"); depth = depth - 1
      end
      return
    end
    lines = lines + 1
    if CALLS and chance(5) then
      local o = pick{"o", "T.o", "O[" .. key() .. "]"}
      if chance(2) then
        w((pick{"i%d = %s:get(%s)", "i%d = %s:get(%s) + 1", "%s = %s:area(%s)", "%s = %s:area(%s)", "%s:set(%s, %s)",
          "%s:set(%s, %s):set(1, 0.5)", "i%d, %s = %s:both(%s, %s)"}:gsub("^i%%d", "i" .. R(NI)):gsub("^%%s =", F() .. " =")
          :gsub(", %%s = ", ", " .. F() .. " = "):gsub("%%s:", o .. ":"):gsub("get%(%%s", "get(" .. I()):gsub("area%(%%s", "area(" .. F())
          :gsub("%(%%s, %%s", "(" .. I() .. ", " .. F())))
        return
      end
      if chance(3) then
        w((pick{"b = cv(@)", "c, b = cw(@)", "b = cv(ct(@))", "b = cw(1, ct(@))", "b = cv(cw(@))", "b = cp(ct(@))", "b, c = cw(c)"}
          :gsub("@", args(true)) .. pick{"", " if b then c = c + 1 end"}))
        return
      end
      w(pick{("i%d, %s = ct(%s)"):format(R(NI), F(), args(true)), ("i%d = lset(%s, %s)"):format(R(NI), I(), F()),
        "lget()", "s = s + lget()", "W.q = " .. I(), "W.none = " .. F(), "b = cp(" .. args(true) .. ")", "if b then c = c + 1 end"})
      return
    end
    local k = R(31)
    if k <= 6 then w(I() == "" and "" or ("i%d = %s"):format(R(NI), iexp()))
    elseif k <= 12 then w(F() .. " = " .. fexp())
    elseif k == 13 then w("s = s + " .. pick{fexp(), F(), iexp()})
    elseif k == 14 then w("c = c + 1")
    elseif k <= 16 then w("G[" .. key() .. "] = " .. fexp())
    elseif k == 17 then w("A[" .. key() .. "] = " .. iexp())
    elseif k == 18 then w("O[" .. key() .. "]." .. pick{"x = " .. fexp(), "y = " .. iexp()})
    elseif k == 19 then w(pick{"o.x = ", "o.p = ", "T.x = ", "UF = "} .. fexp())
    elseif k == 20 then w(pick{"o.y = ", "o.n = ", "UI = "} .. iexp())
    elseif k == 21 then local a = key(); w(("G[%s] = G[%s] %s %s"):format(a, a, pick{"+", "*", "-"}, F()))
    elseif k == 22 then w("M[" .. key() .. "][" .. key() .. "] = " .. fexp())
    elseif k == 23 then local a, b = F(), F(); w(a .. ", " .. b .. " = " .. b .. ", " .. a)
    elseif k == 24 then w(("if %s then break end"):format(cond()))
    elseif k == 25 then w(("if %s then return s, c, i1, f1 end"):format(cond()))
    elseif k <= 28 and depth < 4 then
      depth = depth + 1; w("if " .. cond() .. " then"); block(3)
      if chance(2) then w("else"); block(3) end
      w("end"); depth = depth - 1
    elseif depth < 3 and lines < 40 then
      nl = nl + 1; local v = "j" .. nl
      local kind = R(8); depth = depth + 1
      if CALLS and chance(3) then
        nl = nl + 1; local x = "j" .. nl
        w("for " .. v .. pick{"", ", " .. x} .. " in " .. pick{"up, n, 1", "down, G, 9", "items, A, 0", "cond, 8, 0", "tail, 8, 0", "count(8)", "range(n)"} .. " do")
        idx[#idx + 1] = v; block(6); idx[#idx] = nil; w("end")
      elseif kind <= 6 then
        w("for " .. v .. " = " .. pick{"1, n", "2, n - 1", "1, 8", "n, 1, -1", "1, n, 2", "k + 1, 6", "8, 2, -3", "3, k", "1, #A - 2",
          "1, n, (k & 3) + 1", "n, 1, -(k & 3) - 1", "k, n / 2", "9.5, 1, -2", "1, n * 0.9, k & 3 | 1"} .. " do")
        idx[#idx + 1] = v; block(6); idx[#idx] = nil; w("end")
      else
        w("local " .. v .. " = " .. R(1, 3))
        w(kind == 7 and "while " .. v .. " < 8 " .. (chance(3) and "and " .. cond() or "") .. " do" or "repeat")
        if chance(2) then w(v .. " = " .. v .. " + 1"); idx[#idx + 1] = v; block(5); idx[#idx] = nil
        else idx[#idx + 1] = v; block(3); idx[#idx] = nil; w(v .. " = " .. v .. " + " .. R(2)) end
        w(kind == 7 and "end" or "until " .. v .. " > 7" .. pick{"", "", " or " .. cond(), " and (" .. cond() .. " or " .. v .. " > 12)"})
      end
      depth = depth - 1
    else w(F() .. " = " .. F() .. " * 0.5") end
  end
  function block (n) for _ = 1, R(n) do stat() end if chance(8) then w "do end" end end
  w("do local UI, UF, T, UB, US, UN, UG = 4, 2.5, {x = 1.5, y = 2, o = obj(2)}, true, 'n1', nil, show")
  w("function f" .. f .. " (A, G, H, O, M, o, n, k, B, S)")
  w("local s, c = " .. pick{"0", "0.0"} .. ", 0")
  for i = 1, NI do w(("local i%d = %d"):format(i, R(-3, 20))) end
  for i = 1, NF do w(("local f%d = %d.25"):format(i, R(-3, 9))) end
  if CALLS then
    w("local b, li, lf = false, 1, 0.5")
    w("local function lset (i, x) li = i; " .. pick{"lf = x", "lf = lf * 0.5 + x", "if i > 3 then s = s + x end", "c = c + 1"} .. " return li end")
    w("local function lget () " .. pick{"", "li = li + 1 ", "f1 = lf "} .. "return " .. pick{"li", "lf", "li + lf", "i1"} .. " end")
  end
  if others then w(("local b1, b2, t1, t2 = %s, %s, 'n1', %s"):format(pick{"true", "false", "nil"}, pick{"true", "false"},
    pick{"'n2'", "nil", "o", "'n3'"})) end
  local v = "j0"
  w("for j0 = " .. pick{"1, n", "1, 8", "2, n - 1", "n, 1, -1", "1, n, 3"} .. " do")
  idx[2] = v; depth = 1
  for _ = 1, R(2, 9) do stat() end
  w "end"
  local r = CALLS and {"s", "c", "b", "li", "lf"} or {"s", "c"}
  for i = 1, NI do r[#r + 1] = "i" .. i end
  for i = 1, NF do r[#r + 1] = "f" .. i end
  if others then r[#r + 1] = "b1, b2, t1, t2" end
  w("return " .. table.concat(r, ", ") .. " end")
  w("function g" .. f .. " () return UI, UF, T.x, UB, US end end")
end
w "local f1, f2, f3, g1, g2, g3"
for f = 1, 3 do gen(f) end
for f = 1, 3 do
  if CALLS then w("CL = " .. pick{"C", "D"}) end
  w(("do local A, G, H, O, M, o, n, k, B, S = ints(10), flts(10), flts(12), objs(10), mat(10), obj(5), 8, 0, bools(10), strs(10)"))
  w("o.on, o.off, o.name, o.g, o.none, o.z = true, false, 'n2', show, 1, " .. pick{"nil", "true", "'z'"} .. "; o.none = nil")
  w(("for turn = 1, %d do"):format(R(6, 14)))
  if CALLS and chance(2) then w(("if turn == %d then cl%d(%d) end"):format(R(3, 9), f, R(7))) end
  if CALLS and chance(3) then
    w(("if turn == %d then %s end"):format(R(3, 9), pick{"CL = D; O[4] = obj(4); CL = C", "o.get = function () return 9 end",
      "C.area = function (self, x) return x end", "C.__add = D.__add", "C.__lt = C.__le", "C.__eq = nil", "D.__eq = C.__eq",
      "getmetatable(W).__index = {p = 3, none = 2}", "getmetatable(W).__newindex = nil", "W.p = 5", "debug.setmetatable(1, {__div = function () return 0.5 end})", "D.get = nil", "D.get = function () return 4 end", "C.get, C.both = nil",
      "setmetatable(o, C)", "O[3].z = 1", "C.set = function (self) return self end", "closing = setmetatable({}, {__close = function () print('closed') end})",
      "up = down", "up = function (n, i) if i < 3 then return i + 1, 'x' end end", "up = tail", "for i = 1, #O do setmetatable(O[i], D) end"}))
  end
  for _ = 1, R(0, 3) do
    w(("if turn == %d then %s end"):format(R(3, 9), pick{"A[4] = 1.5", "G[3] = 7", "G = flts(5)", "O[5] = {y = 3, x = 2.5}",
      "o = {x = 1, y = 2.5, n = 1}", "n = 6.0", "k = 1", "k = 2", "n = 0", "n = 3", "M[2] = nil", "A[6] = nil", "O[3].x = nil", "o.off = nil", "o.none = 5", "o.name = nil", "o.g = print", "B[4] = nil", "S[4] = 5", "S = {}", "o.on = 1",
      "A = ints(40); G = flts(40); O = objs(40); M = mat(40); n = 30",
      "setmetatable(A, {__index = function () return 3 end, __len = function () return 5 end})",
      "math.max = math.min", "math = setmetatable({}, {__index = math})", "math.floor = function (x) return 3 end", "G[4] = 1/0", "G[7] = -0.0", "G[2] = 1e300",
      "setmetatable(o, {__index = {p = 1.5}}); o.p = nil", "G[2] = 0/0", "H = G", "A[3] = math.mininteger", "k = -1"}))
  end
  w(("out(pcall(f%d, A, G, H, O, M, o, n, k, B, S)); out(A, G, o, O, B, S, g%d()) end end"):format(f, f))
end
finish()
