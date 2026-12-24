-- Tier 2: a small function inlined into itself, one whole level of it, with
-- real calls from the inlined frame ('level' in ljit_r_tr.c)
local function P (...) print(...) end

-- 1. trees: the way back into the inlined function, twice for each call
local function mk (d) if d == 0 then return nil end return {k = d, l = mk(d - 1), r = mk(d - 1)} end
local function sum (t) if not t then return 0 end return sum(t.l) + t.k + sum(t.r) end
local function max (t) if not t then return 0 end local x, y = max(t.l), max(t.r); return (x > y and x or y) + 1 end
local t = mk(7)
for i = 1, 100 do sum(t); max(t) end
P(sum(t), max(t))

-- 2. another function is called from the inlined frame: errors, tracebacks and
-- yields there
local hook
local function fib (n) if n < 2 then if n == hook then hook = nil; return coroutine.yield(n) end return n end return fib(n - 1) + fib(n - 2) end
local function vis (n, f) if n < 1 then f(n) return 1 end return vis(n - 1, f) + vis(n - 2, f) end
for i = 1, 100 do fib(i % 9); vis(i % 5, type) end
local co = coroutine.wrap(fib)
hook = 0; P(co(12)); P(co(1000)); P(fib(12))
local n = 0
vis(4, function () n = n + 1; if n % 3 == 1 then P((debug.traceback("t", 1):gsub("%[C%].*", ""))) end end)
P(pcall(vis, 5, function () n = n + 1; if n > 14 then error("deep") end end))

-- 3. missing arguments of the inner calls, and as many as a call gives
--
local function mis (n, b, c)
  if n <= 0 then return (b or 1000) + (c or 500) end
  local s = 0
  do local x = mis(n - 1) s = s + x end
  do local x = mis(n - 2, n, n) s = s + x end
  return s + (c or 0)
end
for i = 1, 200 do mis(i % 6, 1, 2) end
P(mis(9), mis(9, 3), mis(8, 3, 4))
local function two (n) return n - 1, n end
local function opn (n, b, c)
  if n <= 0 then return (b or 1000) + (c or 500) end
  do local x = opn(n - 1, n, n) if x < 0 then return x end end
  return opn(two(n)) + 1
end
for i = 1, 200 do opn(i % 6, 1, 2) end
P(opn(9), opn(9, 3), opn(8, 3, 4))

-- 4. another closure of the same function in the upvalue (t2.level.upv)
local function maker (k)
  local f
  f = function (n) if n < 1 then return k end return f(n - 1) + f(n - 2) * k end
  return f, function (g) f = g end
end
local f, setf = maker(1)
for i = 1, 200 do f(i % 6) end
P(f(9))
local g = maker(2)
setf(g); P(f(5), g(5), f(8))
for i = 1, 300 do f(i % 6) end
P(f(9))

local function pair (k)  -- (the inlined one calls the outer closure)
  local f; f = function (n, g) if n == 0 then return k end return g(n - 1, f) + k end
  return f
end
local a, b = pair(1), pair(10)
for i = 1, 200 do a(i % 6, b); b(i % 6, a); a(i % 6, a) end
P(a(6, b), b(5, a), a(3, a))

-- 5. few CallInfos: new coroutines have one or two (t2.level.room)
local r = 0
for i = 1, 300 do r = r + coroutine.wrap(fib)(i % 12) + coroutine.wrap(sum)(t) + coroutine.wrap(mis)(i % 7) end
P(r)
local up = 0
local function eff (n) up = up + 1; if n <= 0 then return up end return eff(n - 1) + eff(n - 2) end
for i = 1, 50 do eff(i % 5) end
for i = 1, 300 do r = r + coroutine.wrap(eff)(i % 7) end
P(r)
local depth
local function inf (n) if n < 0 then return 0 end depth = n; return inf(n + 1) + inf(n - 1) end
for i = 1, 2 do local ok, m = pcall(inf, 1); P(ok, (tostring(m):gsub("\n.*", "")), depth) end
