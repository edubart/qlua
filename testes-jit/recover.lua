-- recover.lua: what regions assume, changed once.  usage: lua recover.lua KIND CHANGE N
-- (recover.sh).  Each kind has a loop that relies on it, and changes: for good, or
-- for a while and then as before.  Warm up, change, settle, then N more runs.
local floor = math.floor
local function grow (t) for q = 1, 40 do t["grown" .. q] = q end end
local K = {}

local function field () local p = {x = 1.5, y = 2} return p end
K["global"] = function ()
  G1 = 1.5
  return function (n) local s = 0.0 for i = 1, n do s = s + G1 * i end return s end,
    {grow = function () grow(_G) end, back = {function () G1 = "2" end, function () G1 = 1.5 end}}
end
K["library function"] = function ()
  return function (n) local s = 0 for i = 1, n do s = s + math.floor(i + 0.5) end return s end,
    {grow = function () grow(math) end,
     other = function () local m = {} for k, v in pairs(math) do m[k] = v end m.x = 1 math = m end,
     back = {function () math.floor = function (x) return 1 end end, function () math.floor = floor end}}
end
K["library function in callees"] = function ()
  local function f (x) return math.floor(x * 0.5) end
  local function g (x) return math.abs(x - 3) end
  return function (n) local s = 0.0 for i = 1, n do s = s + f(i + 0.5) + g(i + 0.25) end return s end,
    {grow = function () grow(math) end, own = function () math.floor = function (x) return x // 1 end end,
     back = {function () math.floor = function (x) return 1 end end, function () math.floor = floor end}}
end
K["library table"] = function ()             -- another one now and then, at a place of its own
  P1 = {f = floor, g = math.ceil, x = 1}
  local one, two = P1, P1
  return function (n)
    local s = 0
    for i = 1, n do
      if i % 19 == 0 then P1 = two s = s + P1.f(i * 0.5) P1 = one end
      s = s + P1.f(i * 0.5) + P1.g(i * 0.25)
    end
    return s end,
    {odd = function () two = {f = math.sqrt, g = math.sin, h = 3, y = 2} end}
end
K["library copy"] = function ()              -- one of the same size, in another order
  local function lib (first)                 -- ("a1" and "c1" have one hash, modulo 2)
    local t = {}
    if first then t.a1 = floor t.c1 = math.ceil else t.c1 = math.ceil t.a1 = floor end
    return t
  end
  L1 = lib(true)
  return function (n) local s = 0 for i = 1, n do s = s + L1.a1(i + 0.5) + L1.c1(i + 0.25) end return s end,
    {other = function () L1 = lib(false) end}
end
K["assert"] = function ()
  local real = assert
  return function (n) local s = 0 for i = 1, n do assert(i) s = s + i end return s end,
    {grow = function () grow(_G) end, back = {function () assert = function (x) return x end end, function () assert = real end}}
end
K["field load"] = function ()
  local p = field()
  return function (n) local s, p = 0.0, p for i = 1, n do s = s + p.x * i end return s end,
    {grow = function () grow(p) end, type = function () p.x = 3 end,
     back = {function () p = {a = 1, b = 2, c = 3, x = 2.5} end, function () p = field() end}}
end
K["field store"] = function ()
  local p = field()
  return function (n) local p = p for i = 1, n do p.x = i * 0.5 end return p.x end,
    {grow = function () grow(p) end, back = {function () p = {a = 1, b = 2, c = 3, x = 2.5} end, function () p = field() end}}
end
K["Lua function"] = function ()
  local function one (x) return x + 0.5 end
  function F1 (x) return x * 0.5 end
  local real = F1
  return function (n) local s = 0.0 for i = 1, n do s = s + F1(i) end return s end,
    {grow = function () grow(_G) end, other = function () F1 = one end, back = {function () F1 = one end, function () F1 = real end}}
end
K["method"] = function ()
  local C = {} C.__index = C
  function C:get (i) return self.x * i end
  local D = {} D.__index = D D.a = 1
  function D:get (i) return self.x + i end
  local o = setmetatable({x = 0.5}, C)
  local keep = o
  return function (n) local s, o = 0.0, o for i = 1, n do s = s + o:get(i) end return s end,
    {grow = function () grow(C) end, other = function () function C:get (i) return i * 0.25 end end,
     back = {function () o = setmetatable({x = 1.5}, D) end, function () o = keep end}}
end
K["__index function"] = function ()
  local M = {get = function (o, i) return o.x * i end}
  local mt = {__index = function (o, k) return M[k] end, z = 1}
  local o = setmetatable({x = 0.5, y = 1}, mt)
  local keep = o
  return function (n) local s, o = 0.0, o for i = 1, n do s = s + o:get(i) end return s end,
    {grow = function () grow(mt) end, ["grow methods"] = function () grow(M) end, ["grow object"] = function () grow(o) end,
     back = {function () o = {x = 1, get = M.get} end, function () o = keep end}}
end
K["item load"] = function ()
  local function new (z) local t = {} for i = 1, 100 do t[i] = i * 0.5 end t[0] = z return t end
  local t = new()
  local keep = t
  return function (n) local s, t = 0.0, t for r = 1, 2 do for i = 1, n do s = s + t[i] end end return s end,
    {type = function () for i = 1, 100 do t[i] = i end end, ["one type"] = function () t[50] = 7 end,
     back = {function () t = {} for i = 100, 1, -1 do t[i] = i * 0.5 end t.x = 1 end, function () t = keep end}}
end
K["item store"] = function ()
  local t = {} for i = 1, 100 do t[i] = i * 0.5 end
  local keep = t
  return function (n) local t = t for r = 1, 2 do for i = 1, n do t[i] = i * 0.25 end end return t[1] end,
    {back = {function () t = {} for i = 1, 100 do t["k" .. i] = i end t[200] = 1 end, function () t = keep end},
     ["metatable"] = function () setmetatable(t, {}) end}
end
K["item 0"] = function ()
  local t = {[0] = 0.5} for i = 1, 100 do t[i] = i * 0.5 end
  return function (n) local s, t = 0.0, t for r = 1, 2 do for i = 0, n - 1 do s = s + t[i] end end return s end,
    {grow = function () grow(t) end}
end
K["upvalue"] = function ()
  local u = 1.5
  return function (n) local s = 0.0 for i = 1, n do s = s + u * i end return s end,
    {type = function () u = 2 end, back = {function () u = 2 end, function () u = 1.5 end}}
end
K["upvalue of a callee"] = function ()
  local u = 1.5
  local function f (x) return u * x end
  return function (n) local s = 0.0 for i = 1, n do s = s + f(i) end return s end,
    {type = function () u = 2 end, back = {function () u = 2 end, function () u = 1.5 end}}
end
K["argument"] = function ()
  local a = 1.5
  local function run (n, a) local s = 0.0 for i = 1, n do s = s + a * i end return s end
  return function (n) return run(n, a) end,
    {type = function () a = 2 end, back = {function () a = 2 end, function () a = 1.5 end}}
end
K["ipairs"] = function ()
  local real, t = ipairs, {}
  for i = 1, 100 do t[i] = i * 0.5 end
  local function f (n) local s = 0.0 for r = 1, 2 do for i, v in ipairs(t) do s = s + v end end return s end
  return function (n) return pcall(f, n) end,  -- (not inlined: its entries count)
    {grow = function () grow(_G) end, type = function () for i = 1, 100 do t[i] = i end end, ["hash part"] = function () for i = 1, 100 do t[i] = nil end grow(t) for i = 100, 1, -1 do t[i] = i * 0.5 end end,
     ["metatable"] = function () setmetatable(t, {}) end, class = function () setmetatable(t, {__index = {n = 1}}) end,
     back = {function () ipairs = function (t) return next, t end end, function () ipairs = real end}}
end
K["metatable"] = function ()
  local p = field()
  return function (n) local s, p = 0.0, p for i = 1, n do s = s + p.x * i p.y = i end return s end,
    {set = function () setmetatable(p, {__index = {z = 1}}) end}
end
K["equality"] = function ()
  local C = {} C.__index = C
  local a, b = setmetatable({}, C), setmetatable({}, C)
  return function (n) local s, a, b = 0, a, b for i = 1, n do if a ~= b then s = s + i end end return s end,
    {grow = function () grow(C) end, back = {function () C.__eq = rawequal end, function () C.__eq = nil end}}
end

local kind, change, n = ...
if not kind then                               -- the list, for recover.sh
  local l = {}
  for k, f in pairs(K) do for c in pairs((select(2, f()))) do l[#l + 1] = k .. "\t" .. c end end
  table.sort(l); print(table.concat(l, "\n")); return
end
local run, changes = K[kind]()
for _ = 1, 100 do run(100) end
local c = changes[change]
if type(c) == "function" then c()
elseif c then c[1]() for _ = 1, 100 do run(100) end c[2]() end
for _ = 1, 1000 do run(100) end
for _ = 1, tonumber(n) do run(100) end
