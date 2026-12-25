-- fuzzgen_vlib.lua SEED: loops with calls of library functions in the value compiler
-- (ljit_r_vstr.h, luaJ_f_call): find, match, gsub, concat, tonumber, insert, remove,
-- several bytes, max and min; results that are nil on some ways, patterns, items and
-- tables that change their kind between the runs, errors
local seed, R, pick, w, finish, chance, percent = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
w [[
local W = {"abbc", "acd", "0x12", "bbb", "", "key = 42", " 7 ", "1e2", "- - -", ("no x "):rep(9), "12.5", "a.b"}
local function str (n) local t = {} for i = 1, n do t[i] = "s" .. i % 7 end return t end
local function mix (n) local t = {} for i = 1, n do t[i] = i % 3 == 0 and i * 0.5 or i end return t end
local function all (t) local r = {} for i = 1, #t do r[i] = type(t[i]) == "table" and "T" or tostring(t[i]) end return table.concat(r, " ") end
local function word (s, p) return s:match(p) end
local function at (s, p) return s:find(p, 1, true) end
local function add (t, v) table.insert(t, v) return #t end
local function top (t) return table.remove(t) end
]]
local PAT = {"'b+'", "'%a+'", "'^(%w)c'", "'(%d+)'", "'%s'", "'()b'", "'[^ ]*$'", "'%.'", "'x*'", "P", "P"}
local function gen (f)
  local depth, lines = 0, 0
  local function S () return pick{"s1", "s2", "s3", "W[i % #W + 1]", "W[j]", "'a b'", "s1"} end
  local function I () return pick{"i", "j", "n1", "n2", tostring(R(-2, 9)), "i & 3"} end
  local function N () return pick{I(), I(), "x1", "x2", "0.5", "3"} end
  local function V () return pick{N(), S()} end
  local function T () return pick{"A", "B", "A"} end
  local function p () return pick(PAT) end
  local function lib ()
    local s = S()
    return pick{
      ("local a, b = %s:find(%s) if a then c = c + a * b else c = c + 1 end"):format(s, p()),
      ("local a, b = %s:find(%s, %s, true) c = c + (a or 0) - (b or 1)"):format(s, pick{"'b'", "' '", "'.'", "''"}, I()),
      ("local m = %s:match(%s) if m then c = c + #tostring(m) s%d = tostring(m) end"):format(s, p(), R(3)),
      ("local m = word(%s, %s) or s%d s%d = m .. ''"):format(s, p(), R(3), R(3)),
      ("local a, b, d = %s:match('(%%a)(.)(.?)') c = c + #(a or '') + #(b or 'xx') + #(d or 'yyy')"):format(s),
      ("local g, k = %s:gsub(%s, %s) c = c + #g + k"):format(s, p(), pick{"'xy'", "''", "'<%0>'", "Q", "7"}),
      ("s%d = %s:gsub(%s, 'z', %s)"):format(R(3), s, p(), I()),
      ("local q = tonumber(%s) if q then c = (c + q) %% 1e6 end"):format(s),
      ("c = c + (tonumber(%s) or %s)"):format(pick{"'12'", "'0x.8'", s, "s1:sub(1, 2)"}, I()),
      ("local a, b, d = %s:byte(%s, %s) c = c + (a or 1) + (b or 2) + (d or 3)"):format(s, pick{"1", "2", "-2"}, pick{"3", "2", "-1"}),
      ("table.insert(%s, %s)"):format(T(), pick{N(), N(), S(), "s1"}),
      ("add(%s, %s)"):format(T(), pick{N(), "s2"}),
      ("local v = table.remove(%s) if v then c = c + (type(v) == 'string' and #v or 1) end"):format(T()),
      ("local v = top(%s) if v == nil then c = c + 3 else %s[1] = v end"):format(T(), T()),
      ("table.insert(C, {%s, i}) local v = %s if type(v) == 'table' then c = c + v[2] + #tostring(v[1]) end"):format(V(), pick{"table.remove(C)", "top(C)", "C[#C]", "C[1]"}),
      ("add(C, {x = %s, y = {i}}) if #C > %d then local v = table.remove(C) c = c + (v.y and v.y[1] or 1) end"):format(V(), R(0, 4)),
      ("c = c + #table.concat({%s, %s}, ',')"):format(V(), V()),
      ("x%d = math.max(%s, %s)"):format(R(2), N(), N()), ("x%d = math.min(%s, %s)"):format(R(2), N(), N()),
      ("n%d = math.max(%s, %s)"):format(R(2), I(), I()),
      ("s%d = table.concat(%s, %s, 1, #%s < 5 and #%s or 5)"):format(R(3), "A", pick{"','", "''", "s1:sub(1, 1)"}, "A", "A"),
      ("c = c + #table.concat(%s)"):format(T()), ("c = c + (at(%s, %s) or 0)"):format(s, pick{"'b'", "s2"}),
      ("s%d = tostring(%s)"):format(R(3), N()), ("s%d = %s .. %s"):format(R(3), I(), pick{"','", "s1:sub(1, 9)"}),
    }
  end
  local block
  local function stat ()
    lines = lines + 1
    local k = R(12)
    if k <= 9 or depth >= 2 or lines > 20 then w("do " .. lib() .. " end")
    else
      depth = depth + 1
      if k <= 11 then
        w("if " .. pick{"i % 3 == 0", "s1 == s2", "x1 < x2", "s1:find('b')", "tonumber(s1)", "#A > 3", "not s2:match('%d')"} .. " then"); block(3)
        if chance(2) then w "else" block(2) end
        w "end"
      else w("for j = 1, " .. pick{"3", "#s1 & 7", "#A & 7"} .. " do"); block(2) w "end" end
      depth = depth - 1
    end
  end
  function block (n) for _ = 1, R(n) do stat() end end
  w("function f" .. f .. " (A, B, P, Q, n)")
  w("local C, c, j, n1, n2, x1, x2 = {}, 0, " .. R(3) .. ", 1, -3, 0.5, " .. pick{"2", "2.25", "1/0"})
  w("local s1, s2, s3 = 'abc', '12', " .. pick{"''", "'bb b'", "W[10]"})
  w "for i = 1, n do"
  for _ = 1, R(1, 5) do stat() end
  w "if #s1 + #s2 + #s3 > 400 then s1, s2, s3 = 'x', 'b1', '5' end"
  w "while #B > 60 do B[#B] = nil end end"
  w "return c, n1, n2, x1, x2, s1, s2, s3, #A, #B, #C end"
end
w "local f1, f2, f3"
for f = 1, 3 do gen(f) end
for f = 1, 3 do
  w(("do local A, B, P, Q = %s, %s, %s, '%%0-' for turn = 1, %d do"):format(pick{"str(9)", "mix(9)", "{}"},
     pick{"str(4)", "mix(4)", "{}"}, pick{"'%d'", "'b'", "'(b)(c)'", "'.-'"}, R(4, 9)))
  if percent(40) then w("if turn == " .. R(3, 6) .. " then " .. pick{"P = '('", "P = '()'", "Q = '%2'", "Q = {b = 'B', a = false}",
    "A = setmetatable({5, 6, 7}, {__index = function (_, k) return k < 9 and k or nil end})", "B = str(3)", "A = mix(3)", "W[3] = 5", "A[2] = {}",
    "Q = function (x) if x == 'b' then return 'BB' end end", "string.match = string.find", "table.insert = function (t, v) t[1] = v end"} .. " end") end
  w(("print(turn, pcall(f%d, A, B, P, Q, %d)) print(pcall(all, A)) print(pcall(all, B)) end end"):format(f, R(20, 120)))
end
finish()
