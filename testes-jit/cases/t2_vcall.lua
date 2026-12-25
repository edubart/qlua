-- calls in the value compiler (ljit_r_vcall.h).  An inlined closure may write a
-- variable of its caller, or one of another activation of it (t2.val.ups, t2.val.nups)
local function run (n, g)
  local s = 0
  local function f (x) s = s + x return s end
  local h = g or f
  for i = 1, n do h(i) end
  return s, h
end
local function other () return select(2, run(0)) end
for _ = 1, 4 do print((run(100))) end
local g = other()
print((run(100, g)), g(0))
print((run(100, g)), g(0))
local function run2 (n, g)  -- the other way round
  local s, c = 0, 0
  local function f (x) s = s + x return s end
  local h = g or f
  for i = 1, n do h(i) c = c + s end
  return c, h
end
local g = select(2, run2(0))
for _ = 1, 4 do print((run2(100, g)), g(0)) end
print((run2(100)), g(0))

-- the function's own upvalue becomes a variable of its own frame, and back
local u, v = 100, 7
local F
F = function (n, join)
  local s, x = u - u, 0
  local function g () return x end
  if join then debug.upvaluejoin(F, 1, g, 1) end
  for i = 1, n do x = x + 1 s = s + u u = u + 1 end
  debug.upvaluejoin(F, 1, function () return v end, 1)
  return s, x
end
for _ = 1, 4 do print(F(100)) end
for _ = 1, 4 do print(F(100, true)) end
print(F(100)) print(u, v)

-- the type of a value that decides a comparison by itself
local function eq (a, b, n)
  local s = 0
  for i = 1, n do if a == b then s = s + i else s = s - 1 end end
  return s
end
local t = {}
print(eq(t, 5, 50), eq(t, 5, 50), eq(t, t, 50), eq(5, 5, 50))
local function neither (a, n) local s = 0 for i = 1, n do if a then s = s + 1 end end return s end
print(neither(t, 50), neither(t, 50), neither(nil, 50), neither(false, 50), neither(5, 50))

-- methods: the class, the object's own function, another layout or class, an
-- inherited one; and a class that changes
local P = {} P.__index = P
function P:len (d) return self.x * d + self.y end
function P:move (d) self.x = self.x + d return self end
local Q = setmetatable({}, P) Q.__index = Q
local function new (c, x) return setmetatable({x = x, y = 1}, c) end
local function sum (t, n) local s = 0 for i = 1, n do s = s + t[i]:len(2) end return s end
local function far (o, n) for i = 1, n do o:move(1):move(2) end return o.x end
local function objs (c) local t = {} for i = 1, 60 do t[i] = new(c, i) end return t end
local ps, qs = objs(P), objs(Q)
for _ = 1, 4 do print(sum(ps, 60), sum(qs, 60), far(ps[1], 60), far(qs[2], 60)) end
ps[30].len = function () return -1000 end print(sum(ps, 60))
qs[30] = setmetatable({y = 2, x = 5, z = 1}, Q) print(sum(qs, 60))
ps[30] = qs[1] print(sum(ps, 60))
ps[30] = setmetatable({x = 1, y = 1}, {__index = function () return function () return 7 end end})
print(sum(ps, 60)) ps[30] = ps[31]
Q.len = function (self) return self.y end print(sum(qs, 60))
P.len = function (self) return self.x end print(sum(ps, 60), sum(qs, 60))
Q.len = nil print(sum(qs, 60))
qs[60] = setmetatable({x = 1, y = 1}, nil) print(pcall(sum, qs, 60))

-- '...' of an inlined function, open arguments and results; exits in them
local function first (...) local a, b = ... return a + (b or 1) end
local function pass (...) return first(...) end
local function two (i) return i, i * 2 end
local function rest (i, ...) if i % 7 == 0 then return ... end return i, ... end
local A = {} for i = 1, 60 do A[i] = i end
local function item (...) local a, b = ... return A[a] + b, select("#", ...) end
local function vsum (n)
  local s, c = 0, 0
  for i = 1, n do
    local a, b = rest(i, 3, 4)
    s = s + first(i, 2) + pass(i) + first(two(i)) + pass(two(i)) + a * b + first(rest(1, two(i)))
  end
  for i = 1, n do local v, k = item(i, i, 7) s = s + v c = c + k end
  return s, c
end
local function vitem (n) local s = 0 for i = 1, n do s = s + (function (...) local a, b = ... return A[a] + b end)(i, 1, 2) end return s end
local get = function (...) local a, b = ... return A[a] + b end
local function vget (n) local s = 0 for i = 1, n do s = s + get(i, 1, 2) end return s end
for _ = 1, 3 do print(vsum(60)) print(vitem(60), vget(60)) end
A[30] = 0.5 print(vget(60)) A[30] = nil print(pcall(vget, 60))
get = function (...) local a = ... error(a > 9 and debug.traceback("x", 1):match("t2_vcall.-\n") or select("#", ...)) end
print(pcall(vget, 60))
do  -- a constant that is returned when a loop has no turn: the other way goes on
  local function inside (points, x, y)
    local r, j = false, #points
    for i = 1, #points do
      local a, b = points[i], points[j]
      if (a[2] > y) ~= (b[2] > y) and
         x < (b[1] - a[1]) * (y - a[2]) / (b[2] - a[2]) + a[1] then r = not r end
      j = i
    end
    return r
  end
  local pts, n = {{0,0}, {4,0}, {4,4}, {0,4}, {1,2}}, 0
  for r = 1, 40 do
    for i = 1, 10 do
      if inside(pts, i * 0.5, r % 7 * 0.6) then n = n + 1 end
    end
  end
  print(n)
end
