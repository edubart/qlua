-- fuzzgen_val.lua SEED: loops of numbers, arrays, fields and upvalues without
-- calls (ljit_r_val.h), nested, with breaks, returns, sums that change their
-- type, many live values, and now and then an item or field of another type;
-- booleans, strings, functions and nil that are moved, compared and tested.
-- Half of them call library functions, too; some have integers in variables of floats
local seed, R, pick, w, finish, chance, percent = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
w [[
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
local nl = 0                       -- names of loop variables
local function gen (f)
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
  local iexp, fexp
  local function ilib ()
    local e = {I(), I(), "A[" .. key() .. "]", "(" .. I() .. " * 3)"}
    return pick{("math.%s(%s, %s)"):format(pick{"min", "max"}, pick(e), pick(e)),
      ("math.%s(%s, %s, %d)"):format(pick{"min", "max"}, pick(e), pick(e), R(-5, 9)),
      ("math.min(%s, math.max(%s, %s))"):format(pick(e), pick(e), pick(e)),
      ("math.abs(%s)"):format(pick(e)), ("math.%s(%s)"):format(pick{"floor", "ceil"}, pick(e)),
      ("math.%s(%s)"):format(pick{"floor", "ceil"}, fexp()), ("math.floor(%s / %s)"):format(I(), I()),
      ("math.tointeger(%s)"):format(pick(e))}
  end
  local function flib ()
    local a, b = pick{F(), F(), fexp(), "G[" .. key() .. "]"}, pick{F(), F(), "1.5", "2.0", "0.0", "-3", I(), "G[" .. key() .. "]"}
    return pick{("(%s) %% (%s)"):format(a, b), ("(%s) // (%s)"):format(a, b), ("(%s) ^ (%s)"):format(a, b),
      ("(%s) ^ %s"):format(a, pick{"2", "0.5", "3", "-1"}), ("math.sqrt(math.abs(%s))"):format(a), ("math.sqrt(%s)"):format(I()),
      ("math.%s(%s, %s)"):format(pick{"min", "max"}, a, F()), ("math.max(%s, 1.5, %s)"):format(F(), F()),
      ("math.%s(%s)"):format(pick{"sin", "cos", "tan", "exp", "log", "atan", "asin", "acos", "abs", "deg", "rad", "tonumber"}, pick{a, I()}):gsub("math.tonumber", "tonumber"),
      ("math.log(%s, %s)"):format(a, pick{"2", "10", "3.5", b}), ("math.atan(%s, %s)"):format(a, b),
      ("math.exp(math.sin(%s) + %s * 0.125) - %s"):format(F(), F(), F())}
  end
  function iexp ()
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
  local function cond ()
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
      if kind <= 6 then
        w("for " .. v .. " = " .. pick{"1, n", "2, n - 1", "1, 8", "n, 1, -1", "1, n, 2", "k + 1, 6", "8, 2, -3", "3, k", "1, #A - 2"} .. " do")
        idx[#idx + 1] = v; block(6); idx[#idx] = nil; w("end")
      else
        w("local " .. v .. " = " .. R(1, 3))
        w(kind == 7 and "while " .. v .. " < 8 do" or "repeat")
        if chance(2) then w(v .. " = " .. v .. " + 1"); idx[#idx + 1] = v; block(5); idx[#idx] = nil
        else idx[#idx + 1] = v; block(3); idx[#idx] = nil; w(v .. " = " .. v .. " + " .. R(2)) end
        w(kind == 7 and "end" or "until " .. v .. " > 7")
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
  if others then w(("local b1, b2, t1, t2 = %s, %s, 'n1', %s"):format(pick{"true", "false", "nil"}, pick{"true", "false"},
    pick{"'n2'", "nil", "o", "'n3'"})) end
  local v = "j0"
  w("for j0 = " .. pick{"1, n", "1, 8", "2, n - 1", "n, 1, -1", "1, n, 3"} .. " do")
  idx[2] = v; depth = 1
  for _ = 1, R(2, 9) do stat() end
  w "end"
  local r = {"s", "c"}
  for i = 1, NI do r[#r + 1] = "i" .. i end
  for i = 1, NF do r[#r + 1] = "f" .. i end
  if others then r[#r + 1] = "b1, b2, t1, t2" end
  w("return " .. table.concat(r, ", ") .. " end")
  w("function g" .. f .. " () return UI, UF, T.x, UB, US end end")
end
w "local f1, f2, f3, g1, g2, g3"
for f = 1, 3 do gen(f) end
for f = 1, 3 do
  w(("do local A, G, H, O, M, o, n, k, B, S = ints(10), flts(10), flts(12), objs(10), mat(10), obj(5), 8, 0, bools(10), strs(10)"))
  w("o.on, o.off, o.name, o.g, o.none, o.z = true, false, 'n2', show, 1, " .. pick{"nil", "true", "'z'"} .. "; o.none = nil")
  w(("for turn = 1, %d do"):format(R(6, 14)))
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
