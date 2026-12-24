-- testes-jit/fuzzgen_chain.lua SEED > prog.lua
-- Hot loops over objects with small '__index' functions, typed so that they
-- rarely fail and mostly become regions with everything inlined: chains
-- 'o:a():b()', calls in arguments of calls, results over the object, swaps by
-- multiple assignment, frames and argument counts of all sizes, objects known
-- by several names, objects that '__index' gives itself and that are called.
-- Late in a loop one thing changes: what the function reads, the object, its
-- class, a yield, an error, a collection, a hook.
local seed = tonumber(arg[1]) or 1; math.randomseed(seed * 104729 + 5)
local R = math.random
local function P (t) return t[R(#t)] end
local function C (p) return R(100) <= p end
local out = {}
local function w (f, ...) out[#out + 1] = select("#", ...) > 0 and f:format(...) or f end
local NG, NO = R(2, 5), R(2, 4)
w("-- fuzzgen_hot.lua %d", seed)
w[[
local A, B, cur, oth, sw, tick, trap = {}, {}, nil, nil, true, 0, 0
cur, oth = A, B
local O = {}
local function id (v)
  if type(v) == "table" then return "#" .. tostring(rawget(v, "id")) end
  if type(v) == "function" then return "fn" end
  if math.type(v) == "float" then return ("%.9g~"):format(v) end
  return (tostring(v):gsub("0x%x+", "@"))
end
local acts = {
  function () cur, oth = oth, cur end, function () sw = not sw end,
  function () if coroutine.isyieldable() then coroutine.yield("y") end end,
  function () error("boom") end, function () collectgarbage() end,
  function () local n = 0; debug.sethook(function (e, l) n = n + 1; tick = tick * 3 % 1021 + (l or #e); if n > 300 then debug.sethook() end end, "crl") end,
  function () A.g1, B.g1 = B.g1, A.g1 end, function () A.o1, B.o1 = B.o1, A.o1 end,
  function () O[1].cls = O[1].cls == A and B or A end, function () O[2].fl = not O[2].fl end,
  function () O[1].g1 = B.g2 end, function () setmetatable(O[2], getmetatable(O[3])) end,
  function () O[1].v = O[1].v + 0.5 end, function () O[3].nx = O[1] end,
  function () getmetatable(O[1]).__index = getmetatable(O[2]).__index end,
  function () debug.sethook(function () end, "", 1) end,
}
local function ev () trap = trap - 1; if trap == 0 then acts[(tick + trap) % #acts + 1]() end return 1 end
local evk = 1]]
local ix = {
  "return cur[k]", "return A[k]", "local v = cur[k]; if v then return v end; return A[k]", "local m = A[k]; if not m then m = B[k] end; return m",
  "if sw then return A[k] end; return B[k]", "if t.fl then return A[k] end; local z = cur[k]; return z", "local c = t.cls; return c[k]",
  "return t.cls[k]", "local a, b, c, d = t, k, 1, 2; local v = cur[a and b]; return v, c, d", "if k == 'me' then return t end; return cur[k]",
  "local m = cur[k]; if m == nil then return t.nx end; return m", "trap = trap - 0; return cur[k]", "local m = A[k]; t.w = t.w; return m",
  "return A[k] or t", "local v = cur[k] or oth[k]; return v", "ev(); return cur[k]", "local v = cur[k]; t[k] = v; return v", "for i = 1, 1 do local v = cur[k]; if v then return v end end return t.nx",
  "if t.v > 3 then return A[k] end; return B[k]", "local m = cur[k]; if m then return m elseif sw then return t end",
}
w("local MT = {")
for i = 1, 3 do w("  {__index = function (t, k%s) %s%s end},", P{"", "", ", x", ", x, y, z"}, P{"if k == 'me' then return t end; ", "local z = k; if z == 'me' then return t end; "}, P(ix)) end
w"}"
local function pad (n) local t = {} for i = 1, n do t[i] = ("local q%d = %s"):format(i, P{i, i + 0.5, "s", "a", "nil"}) end return table.concat(t, "; ") .. (n > 0 and "; " or "") end
local num, obj
local function args (d, V)
  local n, t = P{0, 1, 1, 2, 3, 5}, {}
  for i = 1, n do t[i] = C(65) and num(d + 1, V) or obj(d + 1, V) end
  if n == 0 then t[1] = "1" end
  if type(t[1]) == "string" and n > 0 then t[1] = num(d + 1, V) end
  return table.concat(t, ", ")
end
function obj (d, V)
  local r = R(16)
  if d > 3 or r <= 7 then return P(V.o) end
  if r <= 9 then return obj(d + 1, V) .. P{".nx", ".al"} end
  if r >= 10 and r <= 12 then return obj(d + 1, V) .. (C(30) and ".me" or ":me(" .. args(d, V) .. ")") end
  if r <= 14 and V.no > 0 then return ("%s:o%d(%s)"):format(obj(d + 1, V), R(V.no), args(d, V)) end
  if r == 15 and V.op then return ("(%s %s %s)"):format(obj(d + 1, V), P{"+", "-"}, C(50) and obj(d + 1, V) or num(d + 1, V)) end
  if r == 16 and V.op then return "(-" .. obj(d + 1, V) .. ")" end
  return P(V.o)
end
function num (d, V)
  local r = R(16)
  if d > 3 or r <= 4 then return P(V.n) end
  if r == 5 then return P{"1", "2.5", "3", "7"} end
  if r <= 8 then return obj(d + 1, V) .. P{".v", ".w", ".v", ".cv"} end
  if r <= 13 and V.ng > 0 then return ("%s:g%d(%s)"):format(obj(d + 1, V), R(V.ng), args(d, V)) end
  if r == 14 then return ("(%s %s %s)"):format(num(d + 1, V), P{"+", "-", "*"}, num(d + 1, V)) end
  if r == 15 then return ("(%s < %s and %s or %s)"):format(num(d + 1, V), num(d + 1, V), num(d + 1, V), num(d + 1, V)) end
  return P(V.n)
end
for _, M in ipairs{"A", "B"} do
  for j = 1, NO do
    local V = {o = {"s", "s", "s.nx"}, n = {"a", "s.v"}, no = j - 1, ng = 0}
    w("function %s.o%d (s, a%s) %s%s end", M, j, P{"", ", b", ", b, c, d"}, pad(P{0, 0, 1, 3, 6}),
      P{"return s", "return s.nx", "return s.al, 1", "local r = s.nx; return r", "local n = s.v; local r = s.nx; return r", "local n, r = s.w, s.al; return r", "s = s.nx; return s", "return " .. obj(1, V), "local t = " .. obj(1, V) .. "; return t",
        "if a > 3 then return s end; return s.nx", "s.w = a; return s", "ev(); return s.al"})
  end
  for j = 1, NG do
    local V = {o = {"s", "s", "s.nx"}, n = {"a", "s.v", "s.w"}, no = NO, ng = j - 1}
    w("function %s.g%d (s, a%s) %s%s end", M, j, P{"", ", b", ", b, c, d"}, pad(P{0, 0, 1, 2, 5}),
      P{"return a", "return s.v", "return s.w + a", "s.v = a % 7; return s.w", "s.w = s.w % 5 + 1; return a", "return " .. num(1, V), "local x = " .. num(1, V) .. "; return x",
        "local x, y = " .. num(1, V) .. ", " .. num(1, V) .. "; return y - x", "local r = 0; for i = 1, 3 do r = r + s.v end; return r", "return s.v, s.w", "return s.v * 0.5", "return ev() + s.v", "s = s.nx; return s.v"})
  end
  w("%s.cv = %s", M, P{"3", "2.25"})
end
w("for i = 1, 3 do MT[i].__add = function (a, b) local s = type(a) == 'table' and a or b; return %s end; MT[i].__sub = function (a, b) %s return a end; MT[i].__unm = function (a) return %s end; MT[i].__call = function (a, b, c) return %s end end",
  P{"s", "s.nx", "s:o1(1)"}, P{"", "local x = a.cv;", "ev()"}, P{"a", "a.al", "a:o2(2)", "a:o1(1):o1(2)"}, P{"a", "a.nx", "a:o1(1)", "b"})
w([[
local function reset (m, f)
  cur, oth, sw, tick = A, B, true, 0
  for i = 1, 4 do O[i] = {id = i, v = f and i + 0.5 or i, w = f and 0.25 * i or i * 2, cls = i % 2 == 0 and B or A, fl = i > 1} end
  for i = 1, 4 do O[i].nx = O[i % 4 + 1]; O[i].al = O[(i + 1) % 4 + 1]; setmetatable(O[i], MT[m == 0 and i % 3 + 1 or m]) end
end
local uo]])
local function stmt (d, V)
  local r = R(27)
  if r <= 7 then return ("%s = (%s + %s) %% 1021"):format(P(V.nl), P(V.nl), num(0, V))
  elseif r <= 9 then return P(V.ol) .. " = " .. obj(0, V)
  elseif r == 10 then return ("%s, %s = %s, %s"):format(P(V.ol), P(V.nl), obj(0, V), "(" .. num(0, V) .. ") % 1021")
  elseif r == 11 then local a, b = P(V.ol), P(V.ol); return ("%s, %s = %s, %s"):format(a, b, b, a)
  elseif r == 12 then return ("local x = %s; s = (s + x:g1(i) + x:g%d(2, x)) %% 1021; %s = x"):format(obj(0, V), R(NG), P(V.ol))
  elseif r == 13 then return ("%s = %s:o%d(i):me(%s)"):format(P(V.ol), P(V.o), R(NO), P{"i", "s", "i, c"})
  elseif r == 18 then return ("%s:g%d(%s)"):format(P(V.o), R(NG), args(0, V))
  elseif r == 14 and d < 2 then return ("if %s < %s then %s else %s end"):format(num(1, V), num(1, V), stmt(d + 1, V), stmt(d + 1, V))
  elseif r == 15 and d < 1 then return ("for i = 1, %d do %s; %s end"):format(R(2, 4), stmt(d + 1, V), stmt(d + 1, V))
  elseif r == 16 then return P(V.ol) .. P{".v = ", ".w = "} .. "(" .. num(1, V) .. ") % 13"
  elseif r == 17 then return "if s % 3 == 0 then " .. P(V.ol) .. " = " .. P(V.ol) .. " end"
  elseif r == 27 then return "s = s + ev()"
  elseif r == 19 then return "if i == late then acts[" .. R(16) .. "]() end"
  elseif r == 20 then return "if i == late then id(s) " .. stmt(2, V) .. " end"
  elseif r == 21 then return "sw = " .. P{"not sw", "sw", "i % 2 == 0"}
  elseif r == 22 then return "a, b, c = b, " .. obj(1, V) .. ", a"
  else return ("%s = (%s * 3 + %s) %% 1021"):format(P(V.nl), P(V.nl), num(1, V)) end
end
local NF = R(2, 3)
w"local F = {}"
for f = 1, NF do
  local V = {o = {"a", "b", "c", "a", "b", "uo"}, ol = {"a", "b", "c", "uo"}, n = {"s", "u", "i"}, nl = {"s", "u"}, no = NO, ng = NG, op = C(50)}
  w("F[%d] = function (a, b, c, late)", f)
  w("  uo = b; local s, u = %s, %s", P{"0", "1.5"}, P{"1", "0.25"})
  for i = 1, P{0, 0, 2, 6} do w("  local p%d = %s", i, P{i, "a", "nil"}) end
  w(P{"  for i = 1, %d do", "  for i = 1, %d do", "  local i = 0; while i < %d do i = i + 1"}, R(12, 40))
  for i = 1, R(1, 4) do w("    " .. stmt(0, V) .. ";") end
  w("  end\n  return s, u, a, b, c, uo\nend")
end
w(([[
local n = 0
for it = 1, %d do
  if it %% 5 == 1 then reset(it > 70 and it %% 3 == 0 and it %% 4 or %d, %s) end
  local line = {it}
  for f = 1, #F do
    trap = it > 60 and it %% 7 == 0 and it * 13 %% 97 + 1 or 0
    tick = tick + it
    local co = coroutine.create(F[f])
    local r = table.pack(coroutine.resume(co, O[1], O[it %% 3 + 1], O[3], it > 50 and it %% 9 + 1 or 0))
    local k = 0
    while coroutine.status(co) == "suspended" do k = k + 1; r = table.pack(coroutine.resume(co, k)) end
    if %s then local ok, x, y, z = pcall(F[f], O[2], O[1], O[it %% 4 + 1], it > 60 and 7 or 0); r[r.n + 1] = id(x) .. id(y) .. id(z); r.n = r.n + 1 end
    debug.sethook()
    for i = 1, r.n do r[i] = id(r[i]) end
    line[#line + 1] = table.concat(r, " ") .. ":" .. k .. ":" .. tick
  end
  for i = 1, 4 do line[#line + 1] = id(O[i].v) .. id(O[i].w) .. id(O[i].nx) end
  print(table.concat(line, " "))
end]]):format(P{100, 100, 250}, R(0, 3), P{"false", "true", "it % 2 == 0"}, P{"true", "false"}))
print(table.concat(out, "\n"))
