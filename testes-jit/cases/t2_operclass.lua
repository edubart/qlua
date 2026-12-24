-- Operators and methods of objects in loops: that a metatable leads to a function
-- is checked once, not at every use, until the loop may change it; what
-- the function reads from its upvalues stays known, also behind a condition.
local out = {}
local V, W = {}, {}; V.__index = V; W.__index = W
local cur = V
local function vec (x, y) return setmetatable({x = x, y = y}, V) end
local function wec (x, y) return setmetatable({x = x + 1, y = y}, W) end
local function any (x, y) return setmetatable({x = x, y = y}, cur) end
local function add (a, b) return vec(a.x + b.x, a.y + b.y) end
local function sub (a, b) return vec(a.x - b.x, a.y - b.y) end
local function mul (a, s) if type(a) == "number" then a, s = s, a end return vec(a.x * s, a.y * s) end
local function dot (a, b) return a.x * b.x + a.y * b.y end
local function dot2 (a, b) return a.x * b.x - a.y * b.y end
V.__add = add; V.__sub = sub; V.__mul = mul; V.dot = dot
V.__unm = function (a) return vec(-a.x, -a.y) end
V.__eq = function (a, b) return a.x == b.x end
W.__add = function (a, b) return wec(a.x + b.x, a.y - b.y) end
W.__sub = add; W.__mul = mul; W.dot = dot2; W.__unm = V.__unm; W.__eq = V.__eq
local F = {}

function F.sum (n, l) local a = vec(0, 0)  -- objects of an array and of the turn
  for i = 1, n do local d = l[i] - l[1]; a = a + d * (1 / (d:dot(d) + 1)) end return a.x, a.y end
function F.cond (n, l, p) local a, c = vec(0, 0), 0  -- behind a condition
  for i = 1, n do if l[i] ~= p then a = a + -l[i]; c = c + a:dot(a) end end return a.x, c end
function F.num (n, l) local s = 0
  for i = 1, n do s = s + (2 * l[i]).y end return s end
-- the loop changes them
function F.oper (n, l, t, f, g) local a = vec(0, 0)
  for i = 1, n do a = a * 0.5 + l[i]; if i % 4 == 1 then t.__add = g elseif i % 4 == 3 then t.__add = f end end
  t.__add = f; return a.x, a.y end
function F.method (n, l, t, f, g) local s = 0
  for i = 1, n do s = s * 0.5 + (l[i] * 2):dot(l[1]); if i % 4 == 1 then t.dot = g elseif i % 4 == 3 then t.dot = f end end
  t.dot = f; return s end
function F.meta (n, l, a, b) local s = 0  -- the metatable of the same object
  local o = l[1]
  for i = 1, n do s = s * 0.5 + (o + l[2]).y; if i % 4 == 1 then setmetatable(o, b) elseif i % 4 == 3 then setmetatable(o, a) end end
  setmetatable(o, a); return s end
function F.class (n, a, b) local s = 0  -- the metatable of new objects
  for i = 1, n do s = s * 0.5 + any(i, 1):dot(any(2, 3)); if i % 4 == 1 then cur = b elseif i % 4 == 3 then cur = a end end
  cur = a; return s end
function F.up (n, l, f, g) local s = 0  -- the constructor
  for i = 1, n do s = s * 0.5 + (l[i] + l[1]).x; if i % 4 == 1 then vec = g elseif i % 4 == 3 then vec = f end end
  vec = f; return s end

local function run (name, n, ...)
  out[#out + 1] = name .. " " .. table.concat({F[name](n, ...)}, " ")
end
local l, m = {}, {}
for i = 1, 300 do l[i] = vec(i % 7, i * 0.5); m[i] = i % 3 == 0 and wec(i % 5, 1.5) or l[i] end
for _ = 1, 3 do
  for _, n in ipairs{0, 1, 2, 150, 300} do
    run("sum", n, l); run("cond", n, l, l[1]); run("cond", n, l, l[n]); run("num", n, l)
    run("oper", n, l, V, add, sub); run("method", n, l, V, dot, dot2)
    run("meta", n, l, V, W); run("class", n, V, W); run("up", n, l, vec, wec)
  end
end
run("sum", 300, m); run("cond", 300, m, m[3]); run("num", 300, m)
run("oper", 300, m, W, W.__add, sub); run("method", 300, m, W, dot2, dot)
-- classes and their functions made anew: the addresses of dead ones come again
for k = 1, 40 do
  local C = {}; C.__index = C
  local function new (x) return setmetatable({x = x}, C) end
  C.__add = function (a, b) return new(a.x + b.x + k) end
  function C.get (a) return a.x * k end
  local a = new(0)
  for i = 1, 60 do a = a + new(i) end
  out[#out + 1] = a:get()
  if k % 8 == 0 then collectgarbage() end
end
print(table.concat(out, "\n"))
