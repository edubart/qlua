-- random loops that store to a field or an item and load it again in the next
-- turn, with other names for the place, parents, '__newindex', calls that
-- change it from outside, and every way out of the loop
local seed = tonumber(arg[1]) or 1
math.randomseed(seed)
local R = math.random
local function pick (t) return t[R(#t)] end
local out = {}
local function w (...) out[#out + 1] = string.format(...) end

w("local function id (x) return x end")
w("local h, run = %s", pick{"100", "-1", "2.0", "2", "1 << 40"})
w("local G = {n = 1, m = 2.5, k = 3}")
w("local A = {n = 5, m = 0.5, k = 2, [1] = 7, [2] = 1.5, [3] = 3}")
-- objects: plain, inheriting, proxies
local nobj = R(2, 5)
local obs = {}
for i = 1, nobj do
  local o = "o" .. i
  obs[i] = o
  local kind = R(9)
  local items = pick{"1, 2, 3, 4", "1.5, 2.5, 3.5, 4.5", "1, 2.5, 3, 4", "10, 20, 30, 40"}
  if kind <= 3 then
    w("local %s = {n = %s, m = %s, k = %d, %s}", o, pick{"0", "1", "0.5"}, pick{"1", "2.25"}, R(4), items)
  elseif kind <= 5 and i > 1 then
    w("local %s = %s", o, pick(obs, i - 1) == o and obs[1] or obs[R(i - 1)])
  elseif kind == 6 and i > 1 then   -- finds fields in a parent
    w("local %s = setmetatable({%s}, {__index = %s})", o, pick{items, items .. ", n = 3", items .. ", m = 1.5"}, obs[R(i - 1)])
  elseif kind == 7 then   -- writes go elsewhere
    w("local %s = setmetatable({%s}, {__index = %s, __newindex = %s})", o,
      pick{items, items .. ", n = 3", items .. ", m = 1.5"}, pick{"G", "A"}, pick{"G", "A"})
  elseif kind == 8 then
    w("local %s = setmetatable({%s}, {__index = function (t, k) return %s end, __newindex = function (t, k, v) %s end})",
      o, pick{items, items .. ", n = 3"}, pick{"G[k]", "A[k]", "k == 'n' and 1 or G[k]"},
      pick{"G[k] = v", "rawset(t, k, v)", "A[k] = v; G.n = G.n + 1"})
  else   -- two parents
    w("local %s = setmetatable({%s, k = 1}, {__index = setmetatable({m = 1.25}, {__index = %s})})", o, items, pick{"G", "A"})
  end
end
local function ob () return pick(obs) end
-- rows: tables in tables; places by an index that itself is stored
w("local M = {{1, 2, 3, 4, n = 1}, {1.5, 2.5, 3.5, 4.5, n = 2}, {5, 6, 7, 8, n = 0.5}, n = 1}")
if R(3) == 1 then w("M[%d] = %s", R(3), pick{"M[1]", "M[2]", ob()}) end
w("local C = {p = 1, q = 2, r = M[%d], s = %s}", R(3), ob())
w("local idx = {%s}", pick{"1, 2, 3", "3, 1, 2", "2, 2, 1"})
-- changes from outside
w("local fs = {}")
w("for i = 1, 60 do fs[i] = id end")
for _ = 1, R(0, 3) do
  w("fs[%d] = function () %s end", R(15, 55), pick{
    ob() .. ".n = " .. pick{"100", "2.5", "nil", "'7'"},
    ob() .. ".m = " .. pick{"3", "0.125", "'2'"},
    ob() .. "[" .. R(3) .. "] = " .. pick{"9", "8.5", "nil", "'4'"},
    "setmetatable(" .. ob() .. ", {__index = A, __newindex = G})",
    "setmetatable(" .. ob() .. ", nil)",
    "local mt = getmetatable(" .. ob() .. "); if mt then mt.__index = " .. pick{"G", "A", "function (t, k) return 4 end"} .. " end",
    "local mt = getmetatable(" .. ob() .. "); if mt then mt.__newindex = " .. pick{"G", "A", "nil"} .. " end",
    "G.n = 50", "A.m = 'x'", "error('out')", "collectgarbage()", "coroutine.yield(1)",
    "rawset(" .. ob() .. ", 'n', 77)", "C.p = 2", "C.r = M[3]", ob() .. "[h] = " .. pick{"5", "nil", "0.5"}, "h = " .. pick{"100", "2", "1"},
    "debug.upvaluejoin(run, " .. R(4) .. ", run, " .. R(4) .. ")", "debug.setupvalue(run, " .. R(4) .. ", A)", "M[1] = M[3]", "M[1][2] = 'z'",
    "for i = 1, 40 do M[1][i] = i end", "C.r.n = 5"})
end
local F = {"n", "n", "m", "k"}
local INRUN
local function place ()
  local o = ob()
  if INRUN and R(3) == 1 then o = "lo" end
  return pick{o .. ".n", o .. ".n", o .. ".m", o .. ".k", o .. "[1]", o .. "[2]",
              o .. "[j]", o .. "[j]", "G.n", "A.n", "M[1][2]", "M[j][2]", "M[j][j]",
              "M[1].n", "C.r.n", "C.r[j]", "C.s.n", "C.s[1]", "M[1][C.p]", o .. "[C.p]",
              o .. "[C.q]", o .. "[100]", o .. "[-1]", o .. "[2.0]", o .. "[h]", o .. "[h]"}
end
INRUN = true
local P = {}
for i = 1, R(2, 4) do P[i] = place() end
local function pl () return R(5) == 1 and place() or pick(P) end
local function val ()
  return pick{"i", "1", "0.5", "x", "x", "c", "(i & 3)", pl(), pl()}
end
local function expr ()
  return pick{val() .. " + " .. val(), val() .. " - " .. val(), val() .. " * 0.5 + " .. val(),
              val() .. " + " .. val() .. " * 0.25", val(), "-" .. val()}
end
INRUN = false
local ms = {}
for i = 1, R(1, 3) do
  ms[i] = "me" .. i
  local f = pick(F)
  w("local function me%d (s, x) %s end", i, pick{
    ("s.%s = s.%s + x; return s.%s"):format(f, f, pick(F)),
    ("local r = s.%s; s.%s = x; return r"):format(f, f),
    ("s[1] = s[1] + x; return s.%s"):format(f),
    ("G.%s = G.%s + x; return x"):format(f, f),
    ("A.%s = A.%s + x; return G.%s"):format(f, f, f), ("A.%s = x; return s.%s"):format(f, f),
    "C.p = C.p % 3 + 1; return M[1][C.p]", "local z = M[2]; z[1] = z[1] + x; return M[1][1]",
    ("%s.%s = %s.%s + 1; return x"):format(obs[1], f, obs[#obs], f)})
end
INRUN = true
local stat
local function block (d, n)
  local t = {}
  for i = 1, n do t[i] = stat(d) end
  return table.concat(t, "; ")
end
function stat (d)
  local k = R(25)
  if k <= 9 then
    local p = pl()
    return ("%s = %s %s %s"):format(p, p, pick{"+", "+", "-"}, val())
  elseif k <= 11 then return ("%s = %s"):format(pl(), expr())
  elseif k <= 13 then return ("x = %s"):format(expr())
  elseif k == 14 then return ("c = %s"):format(pl())
  elseif k <= 16 and d < 2 then
    return ("if %s then %s end"):format(pick{"i & 1 == 0", "x > c", "i % 7 == 3", "i > 30", pl() .. " > 20"}, block(d + 1, R(2)))
  elseif k == 17 then return ("x = %s(%s, %s)"):format(pick(ms), ob(), val())
  elseif k == 18 then return ("rawset(%s, %s, %s)"):format(ob(), pick{"1", "j", "'n'"}, val())
  elseif k == 19 then return ("c = rawget(%s, %s) or c"):format(ob(), pick{"1", "j", "'n'", "'m'"})
  elseif k == 20 then return pick{("local kk, vv = next(%s); if vv == nil then x = x + 1 end"):format(ob()),
      ("table.insert(%s, i); table.remove(%s)"):format(ob(), ob()), ("x = x + #%s"):format(ob())}
  elseif k == 23 then return pick{"C.p = C.p % 3 + 1", "C.p = i % 3 + 1", "C.q = C.p", "C.p = 4 - C.p"}
  elseif k == 24 then return pick{"C.r = M[i % 3 + 1]", "C.s = " .. ob(), "M[1] = M[2]", "C.r, M[2] = M[2], C.r"}
  elseif k == 25 then return ("x = x + (%s or 0)"):format(pick{ob() .. "[C.p]", "M[C.p][1]", "M[j][C.q]"})
  elseif k == 21 then return ("local v = %s; %s = v + 1; x = v"):format(P[1], P[1])
  else return ("%s = %s"):format(pl(), pick{"i", "0.5", "nil", "x"}) end
end
local cg = R(3)
if R(3) > 1 then
  w("for _, o in ipairs{%s, G, A} do o[100] = 1; o[-1] = 2.5; o[1 << 40] = 3 end", table.concat(obs, ", "))
end
-- the variables of the loop change by the debug library
if R(3) == 1 then
  w("fs[%d] = function () for l = 2, 6 do local i = 1; while true do local ok, n = pcall(debug.getlocal, l, i); if not ok or not n then break end; if n == '%s' then debug.setlocal(l, i, %s) end; i = i + 1 end end end",
    R(15, 50), pick{"lo", "lo", "x", "j", "c"}, pick{"o1", obs[#obs], "2", "G"})
end
w("function run (turns, j, q)")
w("  local lo = %s", ob())
w("  local x, c = %s, %s", pick{"0", "1", "0.5"}, pick{"0", "2", "1.5"})
local ntop = R(2)
for l = 1, ntop do
  local head = pick{"for i = 1, turns do", "for i = 1, turns do", "local i = 0; while i < turns do i = i + 1;",
                    "for i = turns, 1, -1 do", "for y = 1, 2 do for i = 1, turns do"}
  w("  %s", head)
  w("    %s", block(0, R(1, 5)))
  if R(2) == 1 then w("    if q then %s end", pick{"pcall(fs[i], i)", "pcall(fs[i], i)", "fs[i](i)"}) end
  if R(4) == 1 then w("    if q and i == %d then %s end", R(20, 50), pick{"break", "error('e' .. i)", "coroutine.yield(x)", "return x"}) end
  if R(2) == 1 then w("    %s", block(1, R(2))) end
  if head:find("for y") then w("  end; %s; end", R(2) == 1 and block(1, 1) or "c = c + 1") else w("  end") end
end
w("  return x, c")
w("end")
w([[
local type = type; local function s (v)
  if math.type(v) == "float" then return ("%%.12g"):format(v) .. "f" end
  return type(v) == 'table' and 'table' or tostring(v)
end
local function show (...)
  local t = {...}
  for i = 1, select('#', ...) do t[i] = s(t[i]) end
  print(table.concat(t, " "))
end]])
w("local objs = {%s, G, A, M[1], M[2], M[3], C}", table.concat(obs, ", "))
w([[
local function dump (h)
  local r = {}
  for i = 1, #objs do
    local o = objs[i]
    r[#r + 1] = s(rawget(o, "n")) .. "," .. s(rawget(o, "m")) .. "," .. s(rawget(o, "k")) .. "," ..
      s(rawget(o, 1)) .. "," .. s(rawget(o, 2)) .. "," .. s(rawget(o, 3)) .. "," .. s(rawget(o, 100)) .. "," .. s(rawget(o, -1)) .. "," .. s(rawget(o, 1 << 40))
  end
  print(h, table.concat(r, " | "))
end
local function reset ()
  for i = 1, #objs do local o = objs[i]
    for _, k in ipairs{"n", "m", "k", 1, 2, 3, 100, -1, 1 << 40} do
      local v = rawget(o, k)
      if type(v) == "number" and not (v > -1e9 and v < 1e9) then rawset(o, k, math.type(v) == "float" and 1.5 or 1) end
    end
  end
end
local function go (n, j, q)
  local co = coroutine.wrap(function () return "end", pcall(run, n, j, q) end)
  for _ = 1, 200 do
    local r = table.pack(co())
    if r[1] == "end" then
      for i = 2, r.n do if type(r[i]) == "string" then r[i] = r[i]:gsub("^.-:%%d+: ", "") end end
      show(table.unpack(r, 1, r.n)); return
    end
    show("y", r[1]); dump("y")
  end
end
for c = 1, %d do pcall(run, 50, idx[c %% 3 + 1]); reset() end
dump("warm")]], pick{30, 60, 200})
w("go(50, 1); dump(1)")
w("go(55, 2, true); dump(2)")
w("for c = 1, 20 do pcall(run, 50, idx[c %% 3 + 1]); reset() end")
w("go(55, 1, true); dump(3); go(3, 3); dump(4)")
print(table.concat(out, "\n"))
