-- fuzzgen_press.lua SEED: loops with more live integers, floats and tables than
-- there are registers, most values used once or twice; results that may take the
-- register of an operand ('reuse', 'lend' in ljit_r_tr.c); items and fields that
-- change their type, metamethods, errors, hooks and calls in between
local seed = tonumber(arg and arg[1]) or 1
math.randomseed(seed, 17)
local R = math.random
local out = {}
local function P (s, ...) out[#out + 1] = select("#", ...) > 0 and s:format(...) or s end
local function pick (t) return t[R(#t)] end
P [[
local function show (...) local t = table.pack(...); for i = 1, t.n do local v = t[i]
  t[i] = math.type(v) == "float" and ("%.14g"):format(v) .. "f" or type(v) == "table" and "T" .. tostring(v.id) or tostring(v) end
  return table.concat(t, " ") end
local MT = {__add = function (a, b) return 3 end, __sub = function (a, b) return 4 end, __mul = function () return 2.5 end,
  __index = function (t, k) return 6 end, __unm = function () return 8 end, __idiv = function () return 1 end, __mod = function () return 5 end}
local function id (x) return x end
local function two (x, y) if x == y then return y end return x end
local U, W = 3, 1.5
]]
for f = 1, 3 do
  local NI, NF = R(3, 9), R(2, 11)
  local live = {}
  local I = function () return "i" .. R(NI) end
  local F = function () return "f" .. R(NF) end
  local depth = 0
  local function iexp ()
    local k = R(16)
    if k <= 4 then return ("%s %s %s"):format(I(), pick{"+", "-", "-", "*"}, I())
    elseif k == 5 then return ("%s - %s"):format(R(9), I())
    elseif k == 6 then return "-" .. I()
    elseif k == 7 then return ("%s // %s"):format(I(), pick{I(), "3", "-2", "8"})
    elseif k == 8 then return ("%s %% %s"):format(I(), pick{I(), "7", "8"})
    elseif k == 9 then return ("A[%s & 7]"):format(I())
    elseif k == 10 then return ("A[j]"):format()
    elseif k == 11 then return "o.a"
    elseif k == 12 then return ("%s %s %s"):format(I(), pick{"&", "|", "~", ">> 1 ~", "<< 2 &"}, I())
    elseif k == 13 then return "id(" .. I() .. ")"
    elseif k == 14 then return ("two(%s, %s)"):format(I(), I())
    elseif k == 15 then return "math." .. pick{"max", "min"} .. ("(%s, %s)"):format(I(), I())
    else return pick{"U", "#A", "j", I()} end
  end
  local function fexp ()
    local k = R(14)
    if k <= 5 then return ("%s %s %s"):format(F(), pick{"+", "-", "-", "*", "/"}, F())
    elseif k == 6 then return ("%s %s %s"):format(F(), pick{"+", "-", "*"}, I())
    elseif k == 7 then return "-" .. F()
    elseif k == 8 then return ("G[%s & 7]"):format(I())
    elseif k == 9 then return pick{"o.f", "p.f", "W"}
    elseif k == 10 then return ("math.%s(%s)"):format(pick{"abs", "sqrt"}, F())
    elseif k == 11 then return ("id(%s)"):format(F())
    elseif k == 12 then return ("G[j] * %s + %s"):format(F(), F())
    elseif k == 13 then return ("%s / 3"):format(I())
    else return F() end
  end
  local block
  local function stat ()
    local k = R(24)
    if k <= 7 then P("%s = %s", I(), iexp())
    elseif k <= 13 then P("%s = %s", F(), fexp())
    elseif k == 14 then P("A[%s & 7] = %s", I(), I())
    elseif k == 15 then P("G[%s & 7] = %s", I(), F())
    elseif k == 16 then P("o.a = %s; o.f = %s", I(), F())
    elseif k == 17 then local a, b = I(), I(); P("%s, %s = %s, %s", a, b, b, a)
    elseif k == 18 then local a, b = F(), F(); P("%s, %s = %s, %s", a, b, b, pick{a, F()})
    elseif k == 19 then P("o = o.n"); if R(2) == 1 then P("p = o.n") end
    elseif k == 20 then P(pick{"U = " .. I(), "W = " .. F(), "o, p = p, o", "if j == 5 then call(o, " .. I() .. ") end"})
    elseif k == 21 then P("if %s then %s = %s end", pick{I() .. " < " .. I(), F() .. " > " .. F(), "j == " .. R(12)}, I(), iexp())
    elseif k == 22 and depth < 2 then
      depth = depth + 1; P("if %s then", pick{I() .. " % 2 == 0", F() .. " < 2", "o.a > " .. I()}); block(3); P("else"); block(3); P("end"); depth = depth - 1
    elseif k == 23 and depth < 2 then
      depth = depth + 1; P(pick{"for j = 1, 5 do", "for j = 6, 2, -1 do", "for j, v in ipairs(A) do i1 = i1 + v"}); block(5); P("end"); depth = depth - 1
    else P("if %s > 1e6 or %s ~= %s or %s < -1e6 then %s = 1.25 end", "f1", "f1", "f1", "f1", "f1") end
  end
  function block (n) for _ = 1, R(n) do stat() end end
  P("local function f%d (A, G, o, p, call)", f)
  for i = 1, NI do P("local i%d = %d", i, R(12)) end
  for i = 1, NF do P("local f%d = %d.5", i, R(9)) end
  P("for j = 1, 12 do")
  for _ = 1, R(6, 22) do stat() end
  for i = 1, NI do if R(2) == 1 then P("i%d = i%d %% 1000", i, i) end end
  P("end")
  local r = {}
  for i = 1, NI do r[#r + 1] = "i" .. i end
  for i = 1, NF do r[#r + 1] = "f" .. i end
  P("return %s, o, p, U, W end", table.concat(r, ", "))
end
P("math.randomseed(%d)", seed)
P [[
local bad = {2.0, 7.25, "3", "x", false, setmetatable({id = 9}, MT), 0, math.mininteger, math.maxinteger}
local cnt = 0
for r = 1, 400 do
  U, W = 3, 1.5
  local A, G = {[0] = 5}, {[0] = 1.5}
  for i = 1, 14 do A[i] = i * 3 % 11 + 1; G[i] = i / 2 + 0.25 end
  local o = {id = 1, a = 4, f = 2.5}; local p = {id = 2, a = 6, f = 0.5}
  local q = {id = 3, a = 9, f = 1.5, n = o}; o.n = p; p.n = q
  local v = bad[math.random(#bad)]
  local call = id
  if r > 150 and r % 3 == 0 then
    local k = math.random(7)
    if k == 1 then A[math.random(0, 7)] = v elseif k == 2 then G[math.random(0, 7)] = v
    elseif k == 3 then q.a = v elseif k == 4 then p.f = v elseif k == 5 then U = v
    elseif k == 6 then W = v else q.n = setmetatable({id = 5}, MT) end
  elseif r > 200 and r % 3 == 1 then
    call = function (o, x) if r % 2 == 0 then o.a = v else for i = 1, 7 do A[i] = v end end end
  elseif r > 300 then
    cnt = 0
    debug.sethook(function () cnt = cnt + 1; if cnt == r - 299 then o.f = v; A[3] = v end; if cnt == 3 * (r - 299) then error("hook") end end, "l")
  end
  local t1 = table.pack(pcall(f1, A, G, o, p, call))
  local t2 = table.pack(pcall(f2, A, G, o, p, call))
  local t3 = table.pack(pcall(f3, A, G, o, p, call))
  debug.sethook()
  if r < 20 or r > 140 then   print(r, show(table.unpack(t1, 1, t1.n))); print(r, show(table.unpack(t2, 1, t2.n))); print(r, show(table.unpack(t3, 1, t3.n)))
  print(show(table.unpack(A, 0, 9)), show(table.unpack(G, 0, 9)), show(o.a, p.f, q.a))
  end
end]]
print(table.concat(out, "\n"))
