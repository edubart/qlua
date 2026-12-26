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

-- metamethods: operators
do
local mt = {} mt.__index = mt
mt.__add = function (a, b) return a.x + b.x end
mt.__mul = function (a, b) if type then end return a.x * b end
mt.__sub = function (a, b) if b == 3 then return a.x end if b == 1 then return -a.x end return a.y - 1 end
mt.__div = function (a, b) return a / b.x end
mt.__mod = function (a, b) a.x = a.x + 1; return a.x, 5 end
mt.__idiv = function (a, b) return b.x - a end
local function V(x) return setmetatable({x = x, y = x * 2}, mt) end
local a, b, t = V(3), V(4.5), {} for i = 1, 50 do t[i] = V(i * 0.5) end
local function f(a, b, n) local s = 0 for i = 1, n do s = s + (a + b) + (a - 3) + (a - i) end return s end
local function g(t, n) local s = 0.0 for i = 2, n do local q = t[i] + t[i - 1] s = s + q s = s + 2 / t[i] + 3 // t[i] end return s end
local function h(a, n) local s = 0 for i = 1, n do s = s + a % i end return s end
local function m(a, n) local s = 0 for i = 1, n do s = s + a * i end return s end
for i = 1, 100 do f(a, b, 50) g(t, 50) h(a, 9) m(a, 50) end
print(f(a, b, 100), g(t, 50), h(a, 9), m(b, 20))
t[30] = setmetatable({x = 1, y = 1}, {__add = function (a, b) return 1000 end, __div = mt.__div, __idiv = mt.__idiv}) print(g(t, 50))
t[30] = {x = 1, y = 1} print(pcall(g, t, 50)) t[30] = 5 print(pcall(g, t, 50)) t[30] = V(1) print(g(t, 50))
mt.__add = function (a, b) return debug.traceback("tb", 1):gsub("%s+", " ") and 7 end print(g(t, 50), f(a, b, 60))
mt.__div = nil print(pcall(g, t, 50))
mt.__div = function (a, b) return b.x end print(g(t, 50))
debug.setmetatable(1, {__div = function () return 0.25 end}) print(g(t, 50)) debug.setmetatable(1, nil) print(g(t, 50))
end

-- comparisons, the unary minus, functions as __index and __newindex
do
local mt = {} mt.__index = mt
mt.__lt = function (a, b) return (type(a) == "table" and a.x or a) < (type(b) == "table" and b.x or b) end
mt.__le = function (a, b) if a.x > b.x then return nil end return a.x end
mt.__eq = function (a, b) return a.x == b.x end
mt.__unm = function (a, b) return a.x + (rawequal(a, b) and 1 or 100) end
local function V(x, m) return setmetatable({x = x}, m or mt) end
local t = {} for i = 1, 40 do t[i] = V((i * 7) % 11) end
local function lt(t, n) local c, d = 0, 0 for i = 2, n do if t[i] < t[i - 1] then c = c + 1 end if t[i] > t[i - 1] then d = d + i end end return c, d end
local function le(t, n) local c, d = 0, 0 for i = 2, n do if t[i] <= t[i - 1] then c = c + 1 else c = c - 2 end local q = t[i] >= t[i - 1] if q then d = d + i end end return c, d end
local function eq(t, n) local c, d = 0, 0 for i = 3, n do if t[i] == t[i - 2] then c = c + 1 end local q = t[i] ~= t[1] if q then d = d + i end end return c, d end
local function um(t, n) local c = 0 for i = 1, n do c = c - -t[i] end return c end
local pl = {} for i = 1, 20 do pl[i] = {i} end pl[21] = pl[3]
local function find(t, x, n) for i = 1, n do if t[i] == x then return i end end end
local mi = {__index = function (o, k) return o.w end, __newindex = function (o, k, v) o.w = o.w + v return 5 end}
local o = setmetatable({w = 1}, mi)
local function ix(o, n) local s = 0 for i = 1, n do s = s + o.zz o.yy = i end return s, rawget(o, "zz") end
local mm = {__index = function (o, k) return o.f end}
local function sf(o, n) local s = 0 for i = 1, n do s = s + o:foo(i) end return s end
local q = setmetatable({f = function (self, i) return self.k + i end, k = 3}, mm)
local function all() print(lt(t, 40)) print(le(t, 40)) print(eq(t, 40)) print(um(t, 40)) print(find(pl, pl[15], 20), find(pl, {}, 20)) o.w = 1 print(ix(o, 40)) print(sf(q, 20)) end
for i = 1, 100 do lt(t, 40) le(t, 40) eq(t, 40) um(t, 40) find(pl, pl[15], 20) o.w = 1 ix(o, 40) sf(q, 20) end
all()
local m2 = {__index = mt, __lt = function (a, b) return 1 end, __le = function () return false end, __eq = function (a, b) return 3 end, __unm = function (a) return 1000 end}
t[20] = V(5, m2) all() t[20] = V(5, {}) print(pcall(lt, t, 40)) print(pcall(le, t, 40)) print(eq(t, 40)) print(pcall(um, t, 40))
t[20] = V(3) all()
pl[7] = V(3) pl[8] = V(4) print(find(pl, V(4), 20), find(pl, pl[15], 20)) setmetatable(pl[1], {}) print(find(pl, pl[15], 20)) getmetatable(pl[1]).__eq = function () return true end print(find(pl, pl[15], 20))
mt.__lt = function (a, b) return debug.traceback("x"):gsub("%s+", " "):gsub("^.*(in metamethod '%w+').*$", "%1") end print(lt(t, 30))
o.w = 1 rawset(o, "zz", 2) print(ix(o, 40)) rawset(o, "yy", 2) print(ix(o, 40)) o.zz = nil print(ix(o, 40)) o.yy = nil print(ix(o, 40))
mi.__newindex = nil print(ix(o, 40)) mi.__index = {zz = 9} print(ix(o, 5)) mi.__index = nil print(pcall(ix, o, 5))
mt.__eq = nil print(eq(t, 40)) mt.__lt = nil print(pcall(lt, t, 9)) mt.__unm = nil print(pcall(um, t, 9))
end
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

-- a metamethod counts as a C call, also where there may be no more (t2.room.ccalls)
do
local o = setmetatable({}, {__add = function (a, b) return b * 2 end})
local function f (n) local s = 0 for i = 1, n do s = s + (o + i) end return s end
for _ = 1, 100 do f(20) end
local r = {}
local function deep (n) r[n] = f(5) if n < 250 then pcall(deep, n + 1) end end
for _ = 1, 3 do r = {} pcall(deep, 1) print(#r) end
end

-- a call in a function that was entered by a tail call is no tail call
do
local function info (n) return n > 58 and debug.traceback("t", 1):gsub("%s+", " "):match("t2_vcall.-in main") or "" end
local function mid (n) local s = info(n) return s end
local function out (n) return mid(n) end
local function f (n) local r for i = 1, n do r = out(i) end return r end
for _ = 1, 9 do f(50) end print(f(60))
end

-- real calls and instructions of tier 1 inside of inlined functions
do
local tconcat, floor = table.concat, math.floor
local function g(a, b) local t = {a, b} return t[1] + t[2] end
local function f(n) local s = 0 for i = 1, n do s = s + g(i, 1) end return s end
local function h(a, x) local s = tostring(a) local u = x * 2 return #s + u, s end
local function k(n) local s, q = 0 for i = 1, n do local a, b = h(i, 0.5) s = s + a q = b end return s, q end
local function big(a, b, c) local z = a for i = 1, 3 do z = z + b * c - i % 2 if z > 1000 then z = z - 1000 end end local y = tostring(z) return #y + z end
local function mid(a) local x = big(a, 2, 3) return x + big(a, 1, 2) end
local function r(n) local s = 0 for i = 1, n do s = (s + mid(i)) % 1001 end return s end
local function va(...) local a, b = ... local s = a .. "x" return s, b end
local function v(n) local s for i = 1, n do local a, b = va(i, i * 0.5) s = a .. b end return s end
local cnt = 0 local function up(x) cnt = cnt + x local s = "" .. cnt return #s end
local function w(n) local s = 0 for i = 1, n do s = s + up(i) end return s, cnt end
for i = 1, 4 do print(f(30)) print(k(30)) print(r(30)) print(v(20)) print(w(20)) end
local function er(i) local s = tostring(i) if i == 17 then error("e" .. debug.traceback("t", 1):gsub("%s+", " ")) end return #s end
local function e(n) local s = 0 for i = 1, n do s = s + er(i) end return s end
print(e(10)) print(e(10)) print(pcall(e, 20))
local co = coroutine.wrap(function (n) local function y(i) local s = coroutine.yield(i) return s end local s = 0 for i = 1, n do s = s + y(i) end return s end)
print(co(12)) for i = 1, 12 do io.write(tostring(co(i)), " ") end print()
end

-- calls of itself: some are inlined, the others go straight to its start; and tail
-- calls of library functions
do
  local up = 0
  local function fib (n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
  local function count (n, ...)  -- more arguments than parameters
    up = up + 1
    if n > 0 then return 1 + count(n - 1, n) + count(n - 2) end
    return select("#", ...)
  end
  local function depth (n) if n == 0 then return 0 end return 1 + depth(n - 1) end
  local function other (n)  -- another function takes its place
    if n < 2 then return n end
    if n == 17 then local f = other; other = function (m) return f(m) + 0.5 end end
    return other(n - 1) + other(n - 2)
  end
  local function twice (n, f)  -- calls another closure of itself, too
    if n <= 0 then return up end
    return twice(n - 1, f) + f(n - 2, f)
  end
  local function make (k) local function f (n, g)
    if n <= 0 then return k end
    return f(n - 1, g) + g(n - 2, f) end return f end
  local function div (a, b) return math.floor(a / b) end
  local function max (...) return math.max(...) end
  local function pair (x, y) return math.min(x, y), up end
  for i = 1, 20 do print(fib(i), count(i % 12), depth(i * 9)) end
  print(up, pcall(depth, 1e7) == false)
  print(other(18), other(15), pcall(fib, "x"), pcall(fib, {}))
  for i = 1, 12 do print(twice(i, twice), make(1)(i, make(2.5))) end
  local s = 0
  for i = 1, 200 do s = s + div(i * 7, 3) + max(i, 7) + pair(i, 20) end
  print(s, pcall(div, {}, 1), pcall(max), div(5, 0.5), pcall(div, 1, 0))
end

-- open results of an inlined function that returns in two ways, one after a real call:
-- the check of the next function leaves with all of them
do
  local function count (...) return select("#", ...), ... end
  local function other (...) return "other", ... end
  local function two (n, a)
    if n > 2 then local x = rawlen(a); return x, a, n end
    return n, a, 7
  end
  local F = {count}
  local function f (n, a) return F[1](n, "x", two(n, a)) end
  local function show (n, ...) return n, select("#", ...), (...) end
  for i = 1, 60 do
    if i > 50 then F[1] = (i % 3 == 0) and other or count end
    local a, b, c = show(f(i % 5, "abcd"))
    if i % 10 == 0 or i > 50 then print(a, b, c) end
  end
end

-- a function that called itself calls another closure of the same code (t2.val.self)
do
  local function make (tag)
    local t = {}
    t.f = function (n)
      if n == 0 then return tag end
      local r = t.f(n - 1)
      return r
    end
    return t
  end
  local a, b = make("a"), make("b")
  local own, s = a.f, ""
  for i = 1, 80 do
    if i > 60 then a.f = (i % 2 == 0) and own or b.f end
    local _, r = pcall(own, 2)
    if i > 56 then s = s .. r end
  end
  print(s)
end

-- one call finds several functions, each inlined in a way of its own (t2.val.callee):
-- results of several types, a loop, open arguments, none and too many of them, tail
-- calls, closures that come and go, and more functions than get a way
do
  local up = 3
  local F = {function (x) return x + up end, function (x) return x * 0.5 end,
    function (x, y) if x > 5 then return x - 1, y end return x end,
    function (x) local s = 0 for i = 1, x & 3 do s = s + i end return s end,
    function (...) return select("#", ...), ... end, function () end,
    function (x) up = x & 3 return up end, math.abs}
  local function sum (n, m, at)
    local s, none = 0, 0
    for i = 1, n do
      local a, b = F[i % m + at](i & 15, i)
      if a then s = s + a + (b or 0) else none = none + 1 end
    end
    return s, none
  end
  local function via (f, ...) return f(...) end
  local function apply (t, f) local r = {} for i = 1, #t do r[i] = f(t[i], i) end return r end
  for m = 1, 8 do print(m, sum(90, m, 1)) end
  for at = 1, 7 do print(at, sum(90, 2, at)) end
  for i = 1, 90 do
    local a, b, c = via(F[i % 5 + 1], i & 7, i)
    if i % 9 == 0 then print(a, b, c) end
  end
  local t = {1, 2, 3, 4, 5, 6, 7, 8}
  for k = 1, 40 do
    local a = apply(t, function (v) return v + k end)
    local b = apply(a, function (v, i) return v * i end)
    local c = apply(b, function (v) return v & 1 == 0 and v or -v end)
    if k % 10 == 0 then print(c[7], c[8]); collectgarbage() end
  end
  F[2] = function (x) error("at " .. x) end
  for i = 1, 40 do
    local ok, e = pcall(sum, i, i > 30 and 2 or 1, 1)
    if i > 28 then print(ok, e) end
  end
end
