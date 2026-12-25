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

-- generic loops whose iterator is a Lua function; exits in it and after it; a
-- value to be closed; an iterator that is changed, or called as a tail call
local function up (n, i) i = i + 1 if i <= n then return i, i * 0.5 end end
local function item2 (t, i) i = i + 1 local v = t[i] if v then return i, v end end
local function also (n, i) return up(n, i + 1) end
local function each (t) local i = 0 return function () i = i + 1 if i <= 40 then return i, t[i] end end end
local function sums (f, s, k) local c = 0 for i, x in f, s, k do c = c + i * x end return c end
local function nest (n, m)
  local c = 0
  for i in up, n, 0 do
    for j, x in up, i, 0 do c = c + x if c == m then return i, j end end
    for j in up, 3, 0 do if j == 2 then break end c = c + j end
  end
  return c
end
local function closes (f, n, c) local s = 0 for i, x in f, n, 0, c do s = s + x if s > 90 then break end end return s end
for _ = 1, 9 do print(sums(up, 40, 0), nest(20, 0.25), nest(20, 100.5), closes(up, 15), closes(up, 40)) end
local t = {} for i = 1, 60 do t[i] = i end
for _ = 1, 3 do print(sums(item2, t, 0), sums(each(t))) end
t[30] = 1.5 print(sums(item2, t, 0), sums(each(t))) t[35] = "x" print(pcall(sums, item2, t, 0))
print(sums(also, 40, 0), sums(up, 20.0, 0), sums(up, 20, 0.5), sums(up, 0, 0))
print(sums(function (_, i) if i < 5 then return i + 1, 2 end end, 0, 0), pcall(sums, function () error("e", 1) end))
local close = setmetatable({}, {__close = function () print "closed" end})
print(closes(up, 15, close), closes(up, 40, close), closes(up, 40, false), pcall(closes, up, 4, 3))
print(sums(function (n, i) if i == 7 then return nil, debug.traceback("x", 1):match("t2_vcall.-\n") end return i + 1, 1 end, 0, 0))
-- (its frame counts as a C call)
local function depth (n) local r = n string.gsub("a", "a", function () local ok, d = pcall(depth, n + 1) r = ok and d or n end) return r end
local odd = setmetatable({}, {__mul = function () return depth(0) end})
local function twice (t, i) i = i + 1 if i < 9 then return i, t[i] * 2 end end
local function sum (f, t) local s = 0 for _, v in f, t, 0 do s = s + v end return s end
for _ = 1, 3 do print(sum(twice, {1, 2, 3, 4, 5, 6, 7, 8})) end
print(sum(twice, {1, 2, 3, 4, 5, 6, odd, 8}), pcall(sum, twice, {1, 2, 3, 4, 5, 6, odd, 8}))

-- code that never ran leaves the region, also in an inlined function
do
local function chk(i, n) if i > n then error("too large " .. i) end return i * 2 end
local err = error
local function f(n, m) local s = 0 for i = 1, n do s = s + chk(i, m) if s < 0 then print(s, math.type(s)) end end return s end
for _ = 1, 100 do f(50, 60) end
print(f(100, 200), pcall(f, 10, 5))
print(f(-5, 1), f(5, 9))
local function neg (n) if n < 0 then err("negative") elseif n > 90 then string.rep("x", 2) end return n end
local function g (n) local s = 0 for i = n, n - 20, -1 do s = s + neg(i) end return s end
for _ = 1, 50 do g(40) end for i = 100, 60, -10 do print(g(i)) end print(pcall(g, 10))
end
