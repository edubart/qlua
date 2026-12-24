-- random programs with '#o' and 'a .. b' of objects with metamethods in Lua
math.randomseed(tonumber(arg[1]))
local r = math.random
local function pick (t) return t[r(#t)] end
local out = {}
local function P (...) out[#out + 1] = string.format(...) end
P("local far, log, G = 1e9, 0, {n = 2.5}")
P("local function num (x) return type(x) == 'number' and x or type(x) == 'table' and (rawget(x, 'n') or 1) or 0 end")
local lens = {"return o.n", "return o.n * 2 + 1", "local k = o.n if k > far then log = log + 1 return -k end return k",
  "return", "return G.n", "o.c = (o.c or 0) + 1 return o.c", "if o.n % 3 == 0 then return 'x' end return 4",
  "return #o.t", "for i = 1, 3 do if i == o.n then return i end end return 0"}
local cats = {"return num(a) + num(b)", "return a", "return b", "local x = num(a) if x > far then log = log + num(b) return 'far' end return x",
  "return setmetatable({n = num(a) + num(b), t = {}}, M)", "return a.n + num(b)", "if a == b then return 0 end return num(b) - num(a)",
  "local s = num(a) if s % 5 == 4 then s = s + G.n end return s", "return num(a) < num(b)", "return -num(a), 5", "G.n = num(b) return G.n"}
for m = 1, 2 do
  P("local M%d; do local M = {} M%d = M M.__index = M", m, m)
  P("M.__len = function (o) %s end", pick(lens))
  P("M.__concat = function (a, b) %s end end", pick(cats))
end
P("local function new (m, n) return setmetatable({n = n, t = {1, 2, n}}, m) end")
P("local o, p, q = new(M1, 3), new(M2, 4.5), new(M%d, 1)", r(2))
local nf = 3
local function obj ()
  return pick{"o", "o", "p", "q", "x", "y", "new(M1, i)", "new(M2, i * 0.5)", "t[i % 3 + 1]"}
end
local function val () return r(3) == 1 and pick{"i", "2.5", "s", "7", "'k'", "u"} or obj() end
for f = 1, nf do
  P("local function f%d (n, x, y)", f)
  P("  local s, u, a, t, z = 0, 0.5, nil, {o, p, x}, 0")
  P("  for i = 1, n do")
  for _ = 1, r(1, 4) do
    local k = r(9)
    if k <= 2 then P("    s = s + num(#%s)", obj())
    elseif k <= 4 then P("    s = s + num(%s .. %s)", obj(), val())
    elseif k == 5 then P("    a = %s .. %s", val(), obj()) P("    u = u * 0.5 + num(a)")
    elseif k == 6 then P("    if #%s == %d then z = z + 1 end", obj(), r(4))
    elseif k == 7 then P("    if %s .. %s then z = z + i end", obj(), obj())
    elseif k == 8 then P("    s = s + num((%s .. %s) .. %s)", obj(), obj(), obj())
    else P("    x, y = y, x") end
  end
  if r(5) == 1 then P("    x.n = i") end
  P("  end")
  P("  return s, u, num(a), z") P("end")
end
P("local function show (i, ...) local t = table.pack(...) for k = 1, t.n do t[k] = type(t[k]) == 'table' and 'T' or tostring(t[k]):gsub('^.-:%%d+:', '') end print(i, log, G.n, table.concat(t, ' ')) end")
P("local function deep (n) if n > 0 then return deep(n - 1) + 1 end return 0 end")
for c = 1, 26 do
  local k = r(14)
  if k == 1 then P("far = %s", pick{"20", "3", "1e9"})
  elseif k == 2 then P("pcall(rawset, M%d, %s, %s)", r(2), pick{"'__len'", "'__concat'"},
       pick{"nil", "function (a, b) return 11 end", "function (a, b) return num(b) end", "rawlen", "function (a) return a.n end"})
  elseif k == 3 then P("debug.setmetatable(%s, %s)", pick{"0", "0"}, pick{"nil", "{__concat = function () return 77 end}"})
  elseif k == 4 then P("getmetatable('').__concat = %s", pick{"nil", "function () return 78 end"})
  elseif k == 5 then P("setmetatable(%s, %s)", pick{"o", "p", "q"}, pick{"M1", "M2"}) end
  P("deep(8)")
  P("for j = 1, %d do local r = table.pack(pcall(f%d, %d, %s, %s)) if j == %d then show(%d, table.unpack(r, 1, r.n)) end end",
    40, r(nf), pick{3, 60, 60}, pick{"o", "p", "q", "o", "G", "'s'"}, pick{"o", "p", "q", "p"}, 40, c)
end
io.write(table.concat(out, "\n"), "\n")
