-- Objects that live for one turn of a loop: the functions that make and use
-- them, the upvalues of these and what the class leads to are looked up once
-- before the loop, until the loop may change them.
local out = {}
local K, N, cur = 3, {a = 2, f = 0.5}, nil
local P = {}; P.__index = P
function P.new (x, y) local o = setmetatable({}, P); o.x = x; o.y = y; return o end
function P:area () return self.x * self.y end
function P:init (x, y) self.x = x; self.y = y end
function P.va (...) local o = setmetatable({}, P); o:init(...); return o end
function P.tail (x) return P.new(x, K) end
local function other (x, y) local o = setmetatable({}, P); o.x = y; o.y = x + 1; return o end
local function sum (o) return o.x + o.y * 2 end
local function up (x) return x * K + N.a - N.f end
local function setn (t) N = t end
local function via (x) return cur(x) + 1 end
local F = {}

function F.new (n) local s = 0
  for i = 1, n do local p = P.new(i, 2); s = s + p:area() end return s end
function F.va (n) local s = 0
  for i = 1, n do local p = P.va(i, 2); s = s + p.x * p.y end return s end
function F.tail (n) local s = 0
  for i = 1, n do s = s + P.tail(i):area() end return s end
function F.up (n) local s = 0
  for i = 1, n do s = s * 0.5 + up(i) + via(i) end return s end
-- the loop changes them
function F.setup (n) local s = 0  -- upvalues of the inlined functions
  for i = 1, n do s = s * 0.5 + up(i) + via(i); if i % 3 == 0 then K = i end end return s end
function F.setin (n, g, h, a, b) local s = 0  -- a table, in an inlined function
  for i = 1, n do s = s * 0.5 + g(i); h(a); a, b = b, a end return s end
function F.setcur (n, a, b) local s = 0
  for i = 1, n do s = s * 0.5 + via(i); if i % 3 == 0 then cur = b elseif i % 3 == 1 then cur = a end end return s end
function F.field (n) local s = 0  -- a field of a table in one
  for i = 1, n do s = s * 0.5 + up(i); if i % 3 == 0 then N.a = i end end return s end
function F.setnew (n, a, b) local s = 0  -- the function that is called
  for i = 1, n do s = s * 0.5 + P.new(i, 2):area(); if i % 4 == 1 then P.new = b elseif i % 4 == 3 then P.new = a end end
  P.new = a; return s end
function F.method (n, a, b) local s = 0
  for i = 1, n do s = s * 0.5 + P.new(i, 2):area(); if i % 4 == 1 then P.area = b elseif i % 4 == 3 then P.area = a end end
  P.area = a; return s end
function F.index (n, a, b) local s = 0
  for i = 1, n do s = s * 0.5 + P.new(i, 2):area(); if i % 4 == 1 then P.__index = b elseif i % 4 == 3 then P.__index = a end end
  P.__index = a; return s end
function F.newidx (n) local s, c = 0, 0
  local function put (t, k, v) c = c + 1; rawset(t, k, v) end
  for i = 1, n do s = s * 0.5 + P.new(i, 2):area(); if i % 8 == 1 then P.__newindex = put elseif i % 8 == 3 then P.__newindex = nil end end
  P.__newindex = nil; return s, c end
function F.gc (n) local s = 0  -- (objects with '__gc' are made)
  for i = 1, n do s = s * 0.5 + P.new(i, 2):area(); if i % 16 == 1 then P.__gc = false elseif i % 16 == 3 then P.__gc = nil end end
  P.__gc = nil; return s end
local function memo (f) local c = {}
  return function (x) local v = c[x]; if v == nil then v = f(x); c[x] = v end return v end end
local lev; lev = memo(function (x) if x < 2 then return x end return lev(x - 1) + 1 end)
function F.bridge (n) local s = 0  -- (nothing is kept: a call in 'lev')
  for i = 1, n do s = s + lev(i % 30) end return s end

local function run (name, n, ...)
  out[#out + 1] = name .. " " .. table.concat({F[name](n, ...)}, " ")
end
local area, Q = P.area, setmetatable({area = sum}, {__index = P})
for k = 1, 24 do
  cur = k % 8 < 4 and up or function (x) return x - K end
  for _, name in ipairs{"new", "va", "tail", "up"} do run(name, 20 + k) end
  -- between two loops, through C
  if k % 6 == 0 then pcall(function () K = K + 1; N.a = N.a * 2 end) end
  if k % 9 == 0 then pcall(rawset, P, "area", k % 18 == 0 and area or sum) end
  if k % 11 == 0 then N = {a = k, f = 1.5} end
end
P.area = area
for k = 1, 8 do
  K = k
  run("setup", 40); run("setin", 40, up, setn, {a = 3, f = 1.5}, {a = 4, f = 2.5}); run("field", 40); run("setnew", 40, P.new, other)
  run("setcur", 40, up, function (x) return x - K end)
  run("method", 40, area, sum); run("index", 40, P, Q); run("newidx", 40)
  run("gc", 40); run("bridge", 40)
end
for i = 1, #out, 9 do print(table.concat(out, " ", i, math.min(i + 8, #out))) end
