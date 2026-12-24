-- testes-jit/fuzzgen_late.lua SEED > prog.lua
-- Objects whose fields are set after 'setmetatable({}, C)': in the constructor,
-- in an 'init' method (also inherited, or with '...'), on some ways only, with
-- values that may be nil, reads of fields that are missing yet (from the class,
-- or by an '__index' function that looks at the object), a '__newindex' that
-- comes and goes, objects that escape between two stores, and errors there.
-- Run: testes-jit/fuzz.sh --gen late --stock --seeds 1..2000
local seed = tonumber(arg[1]) or 1; math.randomseed(seed)
local R = math.random
local function pick (t) return t[R(#t)] end
local function chance (p) return R(100) <= p end
local out = {}
local function w (s) out[#out + 1] = s end
w("-- fuzzgen_late.lua seed " .. seed)
w[[
local A, B, M = {}, {}, {}
A.__index = A; B.__index = B; setmetatable(B, A)
A.a = 100; A.c = 2.5; B.b = 7; A.n = 0
local keep, up, news, odd, seen = {}, nil, 0, nil, 0
local function count (o) local n = 0 for _ in next, o do n = n + 1 end return n end
M.__index = function (o, k) seen = seen + count(o); return A[k] end
local function num (v) if type(v) == "number" then return v end return v and 1 or 2 end
local function show (o)
  if type(o) ~= "table" then
    return math.type(o) == "float" and ("%.10g"):format(o) .. "f" or type(o) == "function" and "F" or tostring(o)
  end
  local t = {}
  for _, k in ipairs{"a", "b", "c", "d", "e", "f", "g", "h", "i", "j"} do
    local v = rawget(o, k)
    if v ~= nil then t[#t + 1] = k .. "=" .. (type(v) == "table" and "T" .. count(v) or show(v)) end
  end
  local m = getmetatable(o)
  return "{" .. table.concat(t, ",") .. "|" .. count(o) .. (m == A and "A" or m == B and "B" or m == M and "M" or "") .. "}"
end
local function put (v) keep[#keep % 20 + 1] = v; return v end
local function pass (v) up = nil; return v end
]]
local F = {"a", "b", "c", "d", "e", "f", "g", "h", "i", "j"}
local nf = R(2, chance(15) and 10 or 5)
local function f () return F[R(nf)] end
local function val (o)
  local r = R(15)
  if r <= 4 then return "x" elseif r <= 6 then return "y" elseif r == 7 then return pick{"1", "0.5", "-3", "'s'", "true"}
  elseif r == 8 then return "odd" elseif r == 9 then return pick{"nil", "false"}
  elseif r == 10 then return "{x, y}" elseif r == 11 then return "num(" .. o .. "." .. f() .. ")"
  elseif r == 12 then return "x + num(y)" elseif r == 13 then return "setmetatable({}, A)" 
  elseif r == 14 then return "pass(x)" else return "num(x) * 2" end
end
local function stores (o, n)
  local t = {}
  for _ = 1, n do
    local r = R(26)
    local set = ("%s.%s = %s"):format(o, f(), val(o))
    if r <= 15 then t[#t + 1] = set
    elseif r == 16 then t[#t + 1] = ("if x %% %d == 0 then %s end"):format(R(2, 9), set)
    elseif r == 17 then t[#t + 1] = ("if x %% 3 == 0 then %s else %s.%s = y end"):format(set, o, f())
    elseif r == 18 then t[#t + 1] = ("if x == %d then put(%s) end"):format(R(30, 60), o)
    elseif r == 19 then t[#t + 1] = ("s = s + num(%s.%s)"):format(o, f())
    elseif r == 20 then t[#t + 1] = ("%s.n = %s.n + 1"):format(o, o)
    elseif r == 21 then t[#t + 1] = ("local z = pass(%s)"):format(pick{"x", o})
    elseif r == 22 then t[#t + 1] = ("%s.%s = %s.%s + x"):format(pick{"A", "B"}, pick{"n", "k"}, "A", "n")
    elseif r == 23 then t[#t + 1] = ("if x > %d then local e = y + {} end"):format(R(50, 70))
    elseif r == 24 then t[#t + 1] = ("rawset(%s, '%s', x)"):format(o, f())
    elseif r == 25 then t[#t + 1] = ("s = s + count(%s)"):format(o)
    else t[#t + 1] = ("for k = 1, 2 do %s end"):format(set) end
  end
  return table.concat(t, "; ")
end
local function ret (o) return "seen = seen + s % 7; return " .. o end
w(("function A:init (x, y) local s = 0; %s; seen = seen + s end"):format(stores("self", R(1, 4))))
w(("function B:init (x, y) local s = 0; %s; %s seen = seen + s end"):format(
  pick{"A.init(self, x, y)", "A.init(self, y, x)", "", stores("self", 1)}, stores("self", R(1, 3)) .. ";"))
w(("function A.sum (o) return num(o.%s) + num(o.%s) end"):format(f(), f()))
local ctor = function (c) return pick{"setmetatable({}, " .. c .. ")", "setmetatable({}, " .. c .. ")",
  ("setmetatable({%s = x}, %s)"):format(f(), c)} end
local forms = {
  function (c) return "local o = " .. ctor(c) .. "; " .. stores("o", R(1, 6)) end,
  function (c) return "local o = {}; setmetatable(o, " .. c .. "); " .. stores("o", R(1, 6)) end,
  function (c) return "local o = {}; " .. stores("o", R(1, 3)) .. "; setmetatable(o, " .. c .. "); " .. stores("o", R(1, 3)) end,
  function (c) return "local o = " .. ctor(c) .. "; o:init(x, y); " .. stores("o", R(0, 2)) end,
  function () return "local o = {}; " .. stores("o", R(1, 6)) end}
for j = 1, 3 do
  local c = pick{"A", "B", "B", "M"}
  local b = forms[R(#forms)](c)
  w(chance(20) and ("local function new%d (...) local s, x, y = 0, ...; %s; %s end"):format(j, b, ret("o"))
    or ("local function new%d (x, y) local s = 0; %s; %s end"):format(j, b, ret("o")))
end
local function use (j)
  return pick{
    ("local o = new%d(i, v); s = s + num(o.%s) + num(o.%s)"):format(j, f(), f()),
    ("local o = new%d(i, i + 1); if getmetatable(o) then s = s + o:sum() end"):format(j),
    ("local o = new%d(v, i); if i == n then last = o end"):format(j),
    ("local o = new%d(i, v); if i %% 25 == 0 then put(o) end; s = s + num(o.%s)"):format(j, f()),
    ("local x, y = i, v; %s; s = s + num(o.%s)"):format(forms[R(#forms)](pick{"A", "B", "M"}), f())}
end
for j = 1, 3 do
  w(("local function run%d (n, v) local s, last = 0, nil for i = 1, n do %s end return s, show(last) end"):format(j, use(j)))
end
w("local vals = {1, 2, 0.5, 'z', false, 3}")
w("for r = 1, 24 do local v = vals[r % #vals + 1]")
if chance(50) then w(("  if r == %d then %s.__newindex = function (o, k, v) news = news + 1; if k ~= '%s' then rawset(o, k, v) end end end"):format(
  R(8, 14), pick{"A", "B", "M"}, f())) end
if chance(30) then w(("  if r == %d then A.__newindex, B.__newindex, M.__newindex = nil end"):format(R(15, 20))) end
if chance(25) then w(("  if r == %d then odd = %s end"):format(R(5, 20), pick{"1", "'odd'", "{}"})) end
if chance(20) then w(("  if r == %d then B.init = A.init end"):format(R(5, 20))) end
if chance(20) then w(("  if r == %d then A.%s = nil end"):format(R(5, 20), f())) end
w[[
  for j, f in ipairs{run1, run2, run3} do
    local ok, s, l = pcall(f, r % 5 == 0 and 80 or 40, v)
    if not ok then s = tostring(s):gsub("0x%x+", "P") end
    print(r, j, ok, show(s), l, news, seen % 65521)
  end
  for i = 1, #keep do io.write(show(keep[i]), " ") end
  print(up == nil, A.n); keep = {}; A.n = 0; A.k = nil; B.k = nil; B.n = nil
end]]
print(table.concat(out, "\n"))
