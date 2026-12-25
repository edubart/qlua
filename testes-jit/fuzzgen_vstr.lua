-- fuzzgen_vstr.lua SEED: loops with strings in the value compiler (ljit_r_val.h,
-- ljit_r_vstr.h): bytes, characters, pieces, joined and formatted ones, their order,
-- types by name; short, long and empty strings; indices outside; between the runs
-- the metatable of strings changes now and then
local seed, R, pick, w, finish, chance, percent = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
w [[
local function strs (n) local t = {} for i = 1, n do
  t[i] = i % 5 == 4 and ("long" .. i % 3):rep(11) or i % 7 == 6 and "" or "n" .. i % 4 end return t end
local function mix (n) local t = {} for i = 1, n do t[i] = i % 3 == 0 and "x" or i % 3 == 1 and i or i * 0.5 end return t end
local function sum (s) local h = #s for i = 1, #s do h = (h * 33 + s:byte(i)) % 1000003 end return h end
local function head (s, k) return s:sub(1, k) end
local function pair (a, b, sep) local r = a .. (sep or "/") .. b if #r > 60 then return r:sub(1, 60) end return r end
local function less (a, b) if a < b then return a end return b, a end
local C, LW = "the quick brown fox; 0123456789", ("0123456789"):rep(6)
]]
local function gen (f)
  local NS, NI, NF = R(1, 5), R(1, 4), R(1, percent(20) and 9 or 3)
  local depth, lines = 0, 0
  local function S () return pick{"s" .. R(NS), "s" .. R(NS), "C", "LW", "S[(i & 7) + 1]", "S[j]"} end
  local function I () return pick{"i", "i" .. R(NI), "i" .. R(NI), "j", "(i & 7) + 1", tostring(R(-3, 9))} end
  local function F () return "f" .. R(NF) end
  local function V () return pick{S(), S(), I(), F(), "s" .. R(NS)} end
  local function at () return pick{"j", "j", "(i & 15) + 1", "j + 1", "1", "3", "-1", "#" .. S(), percent(4) and I() or "2"} end
  local function sexp ()
    local a, k = S(), at()
    return pick{a, a, ("%s:sub(%s, %s)"):format(a, k, k), ("%s:sub(%s, %s)"):format(a, k, k), ("%s:sub(%s, %s)"):format(a, I(), I()),
      ("%s:sub(%s)"):format(a, I()), ("(%s .. %s):sub(1, 60)"):format(V(), V()), ("(%s .. ',' .. %s .. ';' .. %s):sub(-50)"):format(V(), V(), V()),
      ("string.char(%s)"):format(pick{"65 + (i & 15)", "i & 255", "97", "s1 == '' and 66 or 67"}), "string.char(65 + (i & 7), 66, j + 48)",
      ("%s:upper()"):format(a), ("%s:lower()"):format(a), ("%s:reverse()"):format(a), ("%s:rep(%s)"):format(pick{"('ab')", "s1:sub(1, 3)"}, pick{"j", "2", "0"}),
      ("%s:rep(j, '-')"):format(pick{"('ab')", "s1:sub(1, 3)"}), ("('%%d:%%s'):format(%s, %s):sub(1, 90)"):format(I(), V()),
      ("string.format('%%s|%%5d|%%x|%%s', %s, %s, i, %s):sub(1, 70)"):format(V(), I(), V()), ("string.format('%%.3f %%g', %s, %s)"):format(F(), F()),
      ("tostring(%s)"):format(pick{V(), V(), "b"}), ("type(%s)"):format(pick{V(), "b", "S", "M[j]", "nil", "print"}),
      ("math.type(%s)"):format(pick{I(), F(), "M[j]"}) .. " or 'none'", ("assert(%s)"):format(a), ("assert(%s, 'no')"):format(a),
      ("head(%s, %s)"):format(a, at()), ("pair(%s, %s)"):format(V(), V()), ("pair(%s, %s, '%%')"):format(a, I()), ("less(%s, %s)"):format(a, S()),
      "'k'", "''", "'n1'"}
  end
  local function iexp ()
    local a = S()
    return pick{"#" .. a, "#" .. a, ("%s:byte(%s)"):format(a, at()), ("%s:byte(%s)"):format(a, at()), a .. ":byte()", a .. ":len()", "rawlen(" .. a .. ")",
      ("%s + %s"):format(I(), I()), ("#(%s)"):format(sexp()), ("%s * 3 - %s"):format(I(), I()), "string.byte(C, j)"}
  end
  local function cond ()
    return pick{S() .. pick{" == ", " ~= ", " == "} .. S(), S() .. pick{" < ", " <= ", " > ", " >= "} .. S(), S() .. " == " .. pick{"'n1'", "'k'", "''", "'long1long1'"},
      ("%s:sub(%s, %s) == %s"):format(S(), "j", "j", pick{"'q'", "'n'", "s1", "' '"}), ("type(%s) == '%s'"):format(pick{V(), "M[j]"}, pick{"string", "number"}),
      S() .. " < 'm'", "'m' <= " .. S(), ("%s:byte(%s) == %d"):format(S(), at(), R(48, 122)), I() .. " < " .. I(), "b", "not b", "s1 == s2", "tostring(b) == 'true'", sexp() .. " == 'false'"}
  end
  local block
  local function stat ()
    lines = lines + 1
    local k = R(16)
    if k <= 5 then w(("s%d = %s"):format(R(NS), sexp()))
    elseif k <= 8 then w(("i%d = %s"):format(R(NI), iexp()))
    elseif k == 9 then w(F() .. " = " .. F() .. pick{" + ", " * "} .. pick{"0.5", I(), "1.25"})
    elseif k == 10 then w("h = (h * 31 + " .. iexp() .. ") & 0xffffff")
    elseif k == 11 then w("h = (h * 31 + sum(" .. S() .. ")) & 0xffffff")
    elseif k == 12 then w("b = " .. cond())
    elseif k == 13 and percent(40) then w("if " .. cond() .. " then break end")
    elseif depth < 3 and lines < 30 then
      depth = depth + 1
      if k <= 15 then
        w("if " .. cond() .. " then"); block(3)
        if chance(2) then w("else"); block(3) end
        w("end")
      else w("for j = 1, " .. pick{"4", "8", "#s1 & 7"} .. " do"); block(3); w("end") end
      depth = depth - 1
    else w("c = c + 1") end
  end
  function block (n) for _ = 1, R(n) do stat() end end
  w("function f" .. f .. " (S, M, n)")
  w("local h, c, b, j = 0, 0, " .. pick{"true", "false"} .. ", " .. R(1, 3))
  for k = 1, NS do w(("local s%d = %s"):format(k, pick{"'n1'", "''", "'abcdefg'", "C", "LW", "('long1'):rep(11)"})) end
  for k = 1, NI do w(("local i%d = %d"):format(k, R(-2, 9))) end
  for k = 1, NF do w(("local f%d = %d.25"):format(k, R(-3, 9))) end
  w "for i = 1, n do"
  for _ = 1, R(2, 8) do stat() end
  w "end"
  local r = {"h, c, b"}
  for k = 1, NS do r[#r + 1] = "s" .. k end
  for k = 1, NI do r[#r + 1] = "i" .. k end
  for k = 1, NF do r[#r + 1] = "f" .. k end
  w("return " .. table.concat(r, ", ") .. " end")
end
w "local f1, f2, f3"
for f = 1, 3 do gen(f) end
for f = 1, 3 do
  w(("do local S, M = strs(24), mix(24); for turn = 1, %d do"):format(R(4, 9)))
  if percent(12) then w("if turn == 5 then " .. pick{"getmetatable('').__tostring = function (s) return 'T' end",
    "string.sub, string.upper = string.upper, string.sub", "getmetatable('').__index = setmetatable({}, {__index = string})",
    "debug.setmetatable(true, {__tostring = function () return 'B' end})", "S[3] = 7"} .. " end") end
  w(("print(turn, pcall(f%d, S, M, %d)) end end"):format(f, R(20, 90)))
end
finish()
