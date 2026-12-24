-- fuzzgen_swap.lua SEED: loops that look up methods, library functions and
-- fields in every turn or on some ways only, and store there, too, all the time:
-- first what is there already, so that the stores belong to the region, and
-- later something else ('given' in ljit_r_tr.c)
local seed = tonumber(arg and arg[1]) or 1
math.randomseed(seed, 91)
local R = math.random
local out = {}
local function P (s, ...) out[#out + 1] = select("#", ...) > 0 and s:format(...) or s end
local function pick (t) return t[R(#t)] end

P [[
local floor, ceil, abs = math.floor, math.ceil, math.abs
local function ga (self, x) return (self.v * 3 + x) % 1000 end
local function gb (self, x) return (self.v + 7 * x) % 1000 end
local function gc (self, x) return (self.k * 5 - x) % 1000 end
local function pa (self, x) self.v = (self.v + x) % 97; return self.v end
local LIB, LIB2 = {f = floor, x = 1}, {f = ceil, x = 2, y = 3}
local P = {get = ga, put = pa, k = 2}; P.__index = P
local A = setmetatable({k = 3, get = ga}, P); A.__index = A
local B = setmetatable({k = 5}, P); B.__index = B
local C = {get = gc, put = pa, k = 9, pad = 1, pad2 = 2}; C.__index = C
local D = {__index = function (t, k) return P[k] end}
local function new (c, v) return setmetatable({v = v, x = 1}, c) end
local u1, u2, u3 = new(A, 1), new(B, 2), 0
-- what is stored: V.* starts as what is there
local V
local function reset ()
  P.get, A.get, A.k, B.k, C.get, B.get = ga, ga, 3, 5, gc, nil
  A.__index, B.__index = A, B
  math.floor, math.abs = floor, abs
  LIB, LIB2 = {f = floor, x = 1}, {f = ceil, x = 2, y = 3}
  u1, u2 = new(A, 1), new(B, 2)
  V = {get = ga, pget = ga, fl = floor, lf = floor, mt = A, ix = A, v = 4, k = 3, u = u1, lib = LIB, key = "zz", n = 1}
end
reset()
local change = {
  function () V.get = gb end, function () V.pget = gc end, function () V.fl = ceil end,
  function () V.lf = abs end, function () V.mt = B end, function () V.mt = C end, function () V.ix = C end,
  function () V.v = 2.5 end, function () V.k = 1.5 end, function () V.u = u2 end, function () V.u = new(C, 3) end,
  function () V.lib = LIB2 end, function () V.key = "get" end, function () V.key = "v" end, function () V.n = 9 end,
  function () V.v = "7" end, function () V.u = {v = 1, get = gb, put = pa, k = 1, x = 1} end, function () V.lf = "x" end,
  function () V.get = nil end, function () V.mt = D end, function () V.mt = nil end, function () V.key = "k" end,
  function () V.mt = {__index = C} end, function () V.mt = setmetatable({}, {__index = B}); V.mt.__index = V.mt end,
}
local function setu (x) u1 = x end
function P:swap (x) u1 = V.u; return self:get(x) end
function P:both (x) return self:get(x) + u1:get(x) end
C.swap, C.both = P.swap, P.both
local function sgl (f) math.floor = f end
local function sk (o, x) o.v = x end
local function sm (o, m) return setmetatable(o, m) end
local function grow (t) for i = 1, V.n do t["n" .. i] = i end end
local function noise (o) if V.n > 8 then o.get = V.get; o.k = V.k end return 1 end
]]
P(pick{"", "", "noise = load('return function (o) return 1 end')()\n", "grow = function (t) end"})
local OBJ = {"o", "o", "p", "u1", "u2"}
local depthn, n = 0, 0
local MF = {"math.floor", "math.floor", "LIB.f", "math.abs"}
local function value ()
  local k, o = R(12), pick(OBJ)
  if k <= 3 then return ("%s:%s(i)"):format(o, pick{"get", "get", "get", "swap", "both"})
  elseif k == 4 then return ("%s:put(i)"):format(o)
  elseif k <= 7 then return ("%s(%s)"):format(pick(MF), pick{"s * 0.5", "i + 0.5", "s", o .. ".v"})
  elseif k == 8 then return o .. ".v * 2"
  elseif k == 9 then return o .. ".k"
  elseif k == 10 then return ("%s.x + %s.v"):format(o, pick(OBJ))
  elseif k == 11 then return "LIB.x"
  else return ("(%s:get(i) + %s:get(s))"):format(o, pick(OBJ)) end
end
local quiet = R(3) > 1 and {R(41), R(41), R(41)}  -- few kinds of stores
local function store ()
  local o = pick(OBJ)
  local st = {o .. ".v = V.v", "o.v = V.v", "sk(p, V.v)", "A.get = V.get", "P.get = V.pget", "P.get = V.get",
    "math.floor = V.fl", "sgl(V.fl)", "LIB.f = V.lf", "LIB = V.lib", "u1 = V.u", "setu(V.u)", "u1 = o", "o.k = V.k",
    "setmetatable(o, V.mt)", "setmetatable(u1, V.mt)", "sm(p, V.mt)", "A.__index = V.ix", "B.__index = B",
    o .. "[V.key] = V.v", "o.k = nil", "rawset(o, V.key, V.v)", "u2 = u1", "A.k = V.k", "o, p = p, o", "p = u1",
    "LIB2 = LIB", "grow(o)", "grow(A)", "grow(math)", "s = s + noise(o)", "s = s + noise(A)", "table.insert(o, i)",
    "t[#t + 1] = o:get(i)", "o.get = V.key == 'get' and gb or nil", "local q = new(V.mt, i); s = s + q:get(1)",
    "local q = {i, V.v}; s = s + #q", "t = {o.v}", "coroutine.wrap(noise)(o)", "pcall(noise, o)", "collectgarbage('step')"}
  return quiet and st[pick(quiet)] or pick(st)
end
local COND = {"i % 2 == 0", "i % 3 == 1", "i > 2", "i == V.n", "s % 2 == 0", "o.k", "on", "i < 4 or on", "V.n > 1"}
local block
local function stat (d, inl)
  local k = R(14)
  if k <= 4 then P("s = (s * 2 + %s) %% 100003", value())
  elseif k <= 6 then P("%s", "do " .. store() .. " end")
  elseif k <= 8 then
    P("if %s then", pick(COND)); block(d + 1, 2, inl)
    if R(3) == 1 then P("else"); block(d + 1, 2, inl) end
    P("end")
  elseif k == 9 and inl then P("if s %% %d == 0 then break end", R(5, 40))
  elseif k == 10 and d > 1 then P("do local v = %s; s = (s + v) %% 100003 end", value())
  elseif d < 4 then
    local j = R(7); n = n + 1
    local h = pick{"3", "4", "V.n", "2", "0", "6", "#t"}
    if j == 1 or j == 7 then P("for i = 1, %s do", h)
    elseif j == 2 then P("for _, i in ipairs(list) do")
    elseif j == 3 then P("for i, _ in next, list do")
    elseif j == 4 then P("do local i = 0; while i < %s do i = i + 1", h)
    elseif j == 5 then P("do local i = 0; repeat i = i + 1")
    else P("do local i = 0; ::l%d:: i = i + 1; do", n) end
    local id = n
    block(d + 1, 3, j ~= 6)
    if j == 5 then P("until i >= %s end", h) elseif j == 4 then P("end end")
    elseif j == 6 then P("end if i < %s then goto l%d end end", h, id) else P("end") end
  end
end
function block (d, m, inl) for _ = 1, R(m) do stat(d, inl) end end
for f = 1, 2 do
  P("local function f%d (o, p, on)", f)
  P("local s, t, list, i = 0, {1, 2}, {3, 1, 2, 5}, 1")
  if R(3) == 1 then block(1, 2) end
  local j = R(3)
  P(j == 1 and "for i = 1, 8 do" or j == 2 and "for _, i in ipairs{4, 3, 7, 1, 2, 9} do" or "local i = 0; while i < 8 do i = i + 1")
  P("for j = 1, 2 do s = s + %s end", pick{"j", "o.v", "math.floor(j + 0.5)", "u1:get(j)", "p.k"})
  block(1, 6, true)
  P("end")
  P("return s, #t, o.v, p.k end")
end
local nr = 40
P("math.randomseed(%d)", seed)
P [[
local hook = 0
local function sh () hook = hook + 1; if hook == V.n * 7 then for _, x in ipairs{u1, u2} do x.v = V.v; x.get = V.get end; A.get = gb; math.floor = V.fl end end
for r = 1, 60 do
  reset()
  local o, p = new(r % 7 == 3 and B or A, r), new(r % 5 == 2 and A or B, 5)
  if r > 25 then change[math.random(#change)]() end
  if r > 45 then change[math.random(#change)]() end
  if r > 54 then hook = 0; debug.sethook(sh, "l") end
  local r1 = {pcall(f1, o, p, r % 4 == 0)}
  local r2 = {pcall(f2, p, o, r % 5 == 0)}
  debug.sethook()
  reset()
  print(r, table.unpack(r1, 1, 5)); print(r, table.unpack(r2, 1, 5))
end]]
print(table.concat(out, "\n"))
