-- testes-jit/fuzzgen_obj.lua SEED > prog.lua
-- Object graphs behind '__index' functions and tables, in loops: methods that
-- return objects (their fields, themselves, what they were given), chains
-- 'o:nx():get()', the results in registers that are frames of the next call,
-- methods that call methods, objects in upvalues, several names of one object,
-- joins and stores between two calls.  (fuzzgen_mm.lua has scalar results only)
-- Run: testes-jit/fuzz.sh --gen obj --stock --seeds 1..2000
local seed = tonumber(arg[1]) or 1; math.randomseed(seed)
local R = math.random
local function pick (t) return t[R(#t)] end
local function chance (p) return R(100) <= p end
local out = {}
local function w (s) out[#out + 1] = s end
w("-- fuzzgen_obj.lua seed " .. seed)
w[[
local objs, P, Q = {}, {}, {}
local cur, alt, uo, up = P, Q
local sw, cnt = true, 0
local function id (v)
  if type(v) == "table" then return "T" .. tostring(rawget(v, "n")) end
  if type(v) == "function" then return "F" end
  if math.type(v) == "float" then return v ~= v and "nan" or ("%.10g"):format(v) .. "f" end
  return (tostring(v):gsub("0x%x+", "ADDR"))
end
local function acc (s, v)
  if type(v) == "number" then return (s * 3 + v) % 65521 end
  if type(v) == "table" then return (s + rawget(v, "n") * 7) % 65521 end
  return s + (v and 1 or 2)
end]]
-- methods: objects first (names o1..), then numbers (g1..)
local NO, NG = R(3, 6), R(3, 6)
local names = {}
local function pad () local t = {} for i = 1, R(0, 3) do t[i] = ("local l%d = %s "):format(i, pick{"b", "a", "i", "nil", "1"}) end return table.concat(t) end
local function objexp (v, rank, d)  -- expression that gives an object
  local r = R(10)
  if d > 2 or r <= 2 then return v end
  if r <= 5 then return objexp(v, rank, d + 1) .. pick{".nx", ".pv", ".nx", ".far"} end
  if rank < 1 then return v .. ".nx" end
  return objexp(v, rank, d + 1) .. (":o%d(%s)"):format(R(rank), pick{"", "b", "a, i", "a", v, "i, " .. v})
end
local function numexp (v, rk, d)
  local o = objexp(v, NO, d or 1)
  if rk < 1 or chance(35) then return o .. pick{".v", ".w", ".n", ".cv"} end
  return o .. (":g%d(%s)"):format(R(rk), pick{"", "i", "b", "a, i", "2"})
end
local function method (M, k)
  for j = 1, NO do
    local rk = j - 1
    w(("function %s.o%d (a, b, i) %s%s end"):format(M, j, pad(), pick{
      "return a", "return a.nx", "local t = a.nx; return t", "local t = " .. objexp("a", rk, 0) .. "; return t",
      "return " .. objexp("a", rk, 0) .. ", 1", "a = a.pv; return a", "local t = a; a = a.nx; return t",
      "local t = a.nx; local g = t.v; return t", "if b then return b == a and a or a.nx end return a.pv",
      "local t = " .. objexp("a", rk, 1) .. "; local u = " .. objexp("t", rk, 1) .. "; return t",
      "if a.v > 4 then return a.nx else return a.pv end", "cnt = cnt + 1; return a.nx",
      "local t, u = a.nx, a.pv; if sw then return t end; return u"}))
  end
  for j = 1, NG do
    w(("function %s.g%d (a, b, i) %s%s end"):format(M, j, pad(), pick{
      "return a.v", "return a.v + " .. R(9), "local x = a.nx; return x.v * 2", "a.v = a.v % 7 + 1; return a.w",
      "return " .. numexp("a", j - 1, 1), "local t = " .. objexp("a", NO, 0) .. "; return t.w + a.v",
      "a.w = " .. pick{"b", "a.w + 1", "a.v * 0.5", "i"} .. "; return a.v", "return b", "return a",
      "return a.v, a.w", "local s = 0; for q = 1, 3 do s = s + a.v * q end; return s",
      "return " .. numexp("a", j - 1, 1) .. " + a.v"}))
  end
  w(("%s.far = false; %s.cv = %s"):format(M, M, pick{"3", "2.5", "11"}))
end
method("P"); method("Q")
local bodies = {"return cur[k]", "local m = cur[k]; if m then return m end; return o.nx",
  "local m = P[k]; if m then return m end; return Q[k]", "if o.v > 0 then return P[k] end; return Q[k]",
  "local c = o.cls; return c[k]", "if sw then return P[k] end; return Q[k]", "local x, y, z = o.nx, o.v, cur; return z[k]",
  "cnt = cnt + 1; return cur[k]", "local m = cur[k]; o.v = o.v; return m", "return P[k] or o.nx",
  "local m = o.cls; local r = m[k]; if r then return r end; return o.pv", "return (cur[k])", "local c = cur; return c[k], 1",
  "if o.sel then return P[k] end; local z = cur[k]; return z"}
w("local MTs = {")
for i = 1, 3 do
  local b = pick(bodies)
  w(("  {__index = function (o, k%s) %s end},"):format(pick{"", "", ", z", ", ..."}, b))
end
w("  {__index = P}, {__index = setmetatable({}, {__index = function (t, k) return " .. pick{"P[k]", "cur[k]"} .. " end})}, {__index = P}}")
local ops = {}
for ev, op in pairs{__add = "+", __sub = "-", __concat = "..", __lt = "<", __le = "<=", __eq = "==", __len = "#", __unm = "-", __mul = "*"} do ops[#ops + 1] = {ev, op} end
table.sort(ops, function (a, b) return a[1] < b[1] end)
for _, e in ipairs(ops) do
  local cmp = e[1] == "__lt" or e[1] == "__le" or e[1] == "__eq"
  w(("local function m%s (a, b) local t = type(a) == 'table' and a or b; %s end"):format(e[1],
    cmp and pick{"return a.n < b.n", "return t:g1()", "return nil", "return t.nx", "return a.v == b.v"} or
    pick{"return t", "return t.nx", "return t:o1()", "return t:o2(b)", "local x = t:g1() return t", "return t:o1():o2(), 5"}))
  w(("for j = 1, #MTs do MTs[j].%s = m%s end"):format(e[1], e[1]))
end
w[[
local function reset (m, f)
  cur, alt, sw = P, Q, true
  for i = 1, 5 do objs[i] = {n = i, v = f and i + 0.5 or i, w = f and i * 0.25 or i * 2, cls = P, sel = true} end
  for i = 1, 5 do local o = objs[i]; o.nx = objs[i % 5 + 1]; o.pv = objs[(i + 3) % 5 + 1]; setmetatable(o, MTs[m]) end
  uo, up = objs[1], objs[2]
end]]
local vars = {"a", "b", "c", "a", "uo", "up"}
local locs = {"a", "b", "c"}
local function mmexp ()
  local v, u = pick(vars), pick(vars)
  local e = pick(ops)
  if e[1] == "__lt" or e[1] == "__le" or e[1] == "__eq" then return ("(%s %s %s and %s or %s)"):format(v, e[2], u, v, u) end
  if e[1] == "__len" or e[1] == "__unm" then return "(" .. e[2] .. v .. ")" end
  return ("(%s %s %s)"):format(v, e[2], chance(60) and u or pick{"2", "i", "0.5"})
end
local function stmt (d)
  local v, r = pick(vars), R(24)
  if r <= 7 then return "s = acc(s, " .. numexp(v, NG) .. ")"
  elseif r <= 10 then return "s = (s + " .. v .. (":g%d(i)"):format(R(NG)) .. " % 100) % 65521"
  elseif r <= 13 then return pick(vars) .. " = " .. objexp(v, NO, 0) .. " or a"
  elseif r == 14 then return "local x = " .. objexp(v, NO, 0) .. "; s = acc(s, x:g1(i)); s = acc(s, x:g" .. R(NG) .. "()); " .. pick(locs) .. " = x"
  elseif r == 15 then return pick(vars) .. " = " .. mmexp()
  elseif r == 16 then return "s = acc(s, " .. mmexp() .. ":g" .. R(NG) .. "(i))"
  elseif r == 17 then return ("if i == %d and late then %s end"):format(R(7), pick{"cur, alt = alt, cur", "sw = not sw", v .. ".cls = Q",
     "P.g1, Q.g1 = Q.g1, P.g1", "P.o1, Q.o1 = Q.o1, P.o1", v .. ".sel = false", "setmetatable(" .. v .. ", MTs[" .. R(6) .. "])",
     v .. ".g1 = Q.g1", v .. ".nx = " .. pick(vars), v .. ".v = -1", "collectgarbage()", "MTs[1].__index = MTs[2].__index", v .. ".v = '5'"})
  elseif r == 18 then return "if s % 2 == 0 then " .. pick(vars) .. " = " .. pick(vars) .. " end"
  elseif r == 19 and d < 2 then return "if s % 3 == 0 then " .. stmt(d + 1) .. " else " .. stmt(d + 1) .. " end"
  elseif r == 20 and d < 1 then return "for i = 1, 3 do " .. stmt(d + 1) .. " " .. stmt(d + 1) .. " end"
  elseif r == 21 then return pick(vars) .. ".v = " .. pick{"i", "i * 0.5", "s % 9"}
  elseif r == 22 then return "s = s + i * 0.5"
  elseif r == 23 then return "s = acc(s, " .. v .. " == " .. pick(vars) .. ")"
  else return "a, b = b, a" end
end
local NF = R(3, 5)
for f = 1, NF do
  w(("local function f%d (a, b, c, n, late)"):format(f))
  for i = 1, R(0, 3) do w(("  local k%d = %d"):format(i, i)) end
  w("  local s = " .. pick{"0", "0.5", "1"})
  local lp = R(3)
  w(lp == 1 and "  local i = 0; while i < n do i = i + 1" or "  for i = 1, n do")
  for _ = 1, R(2, 6) do w("    " .. stmt(0)) end
  if chance(15) then w("    if late and i == 5 then coroutine.yield(id(a)) end") end
  w("  end\n  return id(s) .. id(a) .. id(b) .. id(c) .. id(uo) .. id(up)\nend")
end
local fs = {} for f = 1, NF do fs[f] = "f" .. f end
w("local fs = {" .. table.concat(fs, ", ") .. "}")
local M0 = R(6)
w(([[
local function trace (e) return (id(e) .. debug.traceback("", 1)):gsub("\n%%s*%%[C%%]: in function 'xpcall'.*", ""):gsub("0x%%x+", "ADDR") end
for it = 1, %d do
  for j, f in ipairs(fs) do
    local late = it > %d
    reset(late and it %% 5 == 0 and it %% 6 + 1 or %d, %s)
    local x, y, z = objs[1], objs[it %% 3 + 1], objs[3]
    if late and it %% 7 == 0 then y = {n = 9, v = 1, w = 1, nx = x, pv = x} end
    local co = coroutine.wrap(function (...) return "r", xpcall(f, trace, ...) end)
    local r, ok, v
    if late and (it + j) %% %d == 0 then  -- hooks: events and named locals
      local h, k = 0, 0
      debug.sethook(function (e, l)
        k = k + 1
        local i = debug.getinfo(2, "nSt")
        local q = e .. (l or "") .. (i.name or "") .. i.namewhat .. tostring(i.istailcall)
        for v = 1, 30 do local n, x = debug.getlocal(2, v); if not n then break end
          if n:sub(1, 1) ~= "(" then q = q .. n .. id(x) end end
        for v = 1, #q do h = (h * 31 + q:byte(v)) %% 1000003 end
        if k > 300 then debug.sethook() end
      end, "%s", %d)
      cnt = cnt + 1
      local ok, v = xpcall(f, trace, x, y, z, 4, false)
      debug.sethook()
      print(it, j, "hook", ok, v, k, h)
    elseif late and (it + j) %% 9 == 0 then
      local n = 0
      r, ok, v = co(x, y, z, 12, late)
      while r ~= "r" do n = n + 1; r, ok, v = co() end
      print(it, j, n, ok, v)
    else
      r, ok, v = co(x, y, z, late and 9 or 30, late)
      while r ~= "r" do r, ok, v = co() end
      print(it, j, ok, v, cnt)
    end
  end
end]]):format(R(50, 80), R(25, 40), M0, pick{"false", "true", "it % 2 == 0", "it > 20"},
  seed % 3 == 0 and 4 or 1000, pick{"l", "crl", "cr", "", "r", "c"}, pick{0, 1, 7, 3}))
print(table.concat(out, "\n"))
