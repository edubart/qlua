-- Functions with several results, and tail calls, inlined: the results come from
-- registers, constants, parameters and each other's places; more or fewer are
-- wanted than there are; types change in the middle; the code leaves inside of the
-- callee, and the frames are those of stock Lua: after a tail call the caller's is
-- gone.
-- decide: compiled 46, rejected 21; entries 3298; deopts 32;

local function two (x) return x + 1, x * 0.5 end
local function swap (x, y) return y, x end
local function rot (x, y, z) return z, x, y end
local function same (x) return x, x, x end
local function none () end
local function one (x) return x end
local function some (x) if x % 3 == 0 then return x end
  if x % 3 == 1 then return x, -x end
  return x, -x, x + 0.25, "s"
end
local function known (n)
  local a, b, c, d, e = 1, 2.5, "c", 0, 0
  local s, t = 0, 0.0
  for i = 1, n do
    a, b = swap(a, b); d, e = two(i); s = s + d; t = t + e
    c, a, b = rot(a, b, c)
    local p, q, r = same(d); s = s + p + q + r
    local u, v = none(i); if u ~= nil or v ~= nil then s = 0 end
    local w, x, y = one(i); s = s + w; if x or y then s = 0 end
    local f, g, h = some(i)
    s = s + f; if g then t = t + g end; if h then t = t * 0.5 + h end
    two(i); s = s + (two(i))
  end
  return a, b, c, d, e, s, t
end
for k = 1, 3 do print(known(100 * k)) end

-- a chain of moves in place: the results are the next arguments
local function fib (n)
  local a, b = 0, 1
  local function step (x, y) return y, x + y end
  for i = 1, n do a, b = step(a, b) end
  return a
end
print(fib(90), fib(10), fib(300))
local function gcd (a, b)
  local function dm (x, y) return x // y, x % y end
  local q, r = 0, 0
  while b ~= 0 do q, r = dm(a, b); a, b = b, r end
  return a, q
end
for i = 1, 40 do gcd(1071 * i, 462) end
print(gcd(1071, 462), gcd(2.0 ^ 40, 48))

-- tail calls
local function inc (x) return x + 1 end
local function twice (f, x) return f(f(x)) end
local function dec (x, ...t) return x - 1 + t.n end   -- (not inlined)
local function pass (x, y) return swap(y, x) end
local function deep (x) return pass(x, x * 2) end
local function pick (x)
  if x % 2 == 0 then return inc(x) elseif x % 5 == 0 then return two(x) end
  return deep(x)
end
local function count (n, acc) if n == 0 then return acc end return count(n - 1, acc + n) end
local function tails (n)
  local s, t = 0, 0
  for i = 1, n do
    s = s + twice(inc, i) + (deep(i))
    local a, b = deep(i); s = s + a - b
    a, b = pick(i); s = s + a + (b or 0)
    s = s + count(i % 7, 0) + dec(i)
    t = t + select("#", deep(i))
  end
  return s, t
end
print(tails(100), tails(500))

-- what is seen from inside: the frames
local tb = debug.traceback
local where
local function err (x) if x > 300 then error("deep " .. x, 2) end return x end
local function info (x)
  if x == 250 then
    local r = {}
    for l = 1, 4 do
      local i = debug.getinfo(l, "Slt")
      if i then r[#r + 1] = i.what .. i.currentline .. tostring(i.istailcall) end
    end
    where = table.concat(r, " ") .. tb("tb", 1):gsub("%[C%].*", "")
  end
  return x, x
end
local function mid (x) return info(x) end
local function mid2 (x) return err(x) end
local function outer (n, f)
  local s = 0
  for i = 1, n do local a, b = f(i); s = s + a + (b or 0) end
  return s
end
print(outer(300, mid)); print(where)
print(pcall(outer, 400, mid2))
print(pcall(outer, 400, function (x) if x == 390 then return x < {} end return two(x) end))
local function arith (x, y) return x + y, x end
local function tarith (x, y) return arith(x, y) end
local function typed (n, v)
  local s = 0
  for i = 1, n do
    local a, b = tarith(i, i == n and v or 1); s = s + a + b
  end
  return s
end
print(typed(300, 1), typed(300, 0.5), typed(300, "7"), pcall(typed, 300, {}))
local co = coroutine.wrap(function ()
  local function y (x) if x % 50 == 0 then coroutine.yield(x) end return x, 1 end
  local function ty (x) return y(x) end
  local s = 0
  for i = 1, 200 do local a, b = ty(i); s = s + a + b end
  return "end", s
end)
for i = 1, 5 do print(co()) end
-- the callee changes
local F = inc
local function via (x) return F(x) end
local function chg (n) local s = 0
  for i = 1, n do s = s + via(i); if i == n // 2 then F = two end end return s end
print(chg(300)); F = inc; print(chg(301))

do  -- the frame of a tail call, seen by a metamethod after the region has left
  local seen
  local obj = setmetatable({}, {__add = function ()
    local i = debug.getinfo(2, "Slt"); seen = i.currentline .. tostring(i.istailcall)
    return 1
  end})
  local function arith (x, y) return x + y, x end
  local function tarith (x, y) return arith(x, y) end
  local function outer (n, v)
    local s = 0
    for i = 1, n do
      local a, b = tarith(i, i == n and v or 1); s = s + a + b
    end
    return s
  end
  print(outer(300, 1), outer(300, obj), seen)
end
