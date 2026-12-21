-- native self-recursion with lazily materialized frames (ljit_rec.h):
-- results of pure self-recursive functions, entry guards (types,
-- rebinding, hooks), deep recursion past the native depth budget
-- (diff.sh modes recd1/recd3 force materializations at every depth),
-- runaway recursion to 'stack overflow' with its traceback and depth;
-- run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local function fib (n)
  if n < 2 then return n end
  return fib(n - 1) + fib(n - 2)
end

case("rec.fib", function (it)
  local t = {}
  for n = -2, 18 do t[#t + 1] = fib(n) end
  return table.concat(t, " ")
end)

case("rec.fib_types", function (it)
  local r = {}
  r[1] = fib(10.0)                     -- float argument: generic calls
  r[2] = math.type(fib(12.0))
  r[3] = fib(2^53 > 0 and 15 or 0)
  r[4] = select(2, pcall(fib, "x"))    -- compare error, same message
  r[5] = select(2, pcall(fib, {}))
  r[6] = select(2, pcall(fib, nil))
  return table.concat(r, " | ", 1, 6)
end)

-- linear recursion deeper than the native depth budget
local function sum (n)
  if n == 0 then return 0 end
  return n + sum(n - 1)
end
case("rec.sum_deep", function (it)
  return sum(10), sum(119), sum(120), sum(121), sum(500), sum(3000 + it)
end)

-- wrapping integer arithmetic, several parameters, values live across calls
local function mix (n, x, y)
  if n <= 0 then return x * 31 + y end
  local a = mix(n - 1, x * 1000003 + 7, y - x)
  local b = mix(n - 2, a, x + 9223372036854775000)
  return a * 3 - b + n
end
case("rec.mix", function (it)
  return mix(8, it, -it), mix(15, math.maxinteger, math.mininteger),
         mix(1, 2, 3), mix(0, 5, 6)
end)

local function ack (m, n)
  if m == 0 then return n + 1 end
  if n == 0 then return ack(m - 1, 1) + 0 end
  return ack(m - 1, ack(m, n - 1)) + 0
end
case("rec.ack", function (it)
  return ack(2, 3), ack(3, 3), ack(1, 200), ack(2, 150)
end)

local function tak (x, y, z)
  if y >= x then return z end
  return tak(tak(x - 1, y, z), tak(y - 1, z, x), tak(z - 1, x, y)) + 0
end
case("rec.tak", function (it)
  return tak(12, 8, 4), tak(14, 9, 3), tak(3, 2, 1)
end)

local function gcd (a, b)
  if a == b then return a end
  if a > b then return gcd(a - b, b) + 0 end
  return gcd(a, b - a) + 0
end
case("rec.gcd", function (it)
  return gcd(1071, 462), gcd(17, 5), gcd(1000, 1), gcd(it, it)
end)

-- the function variable rebound (between calls, and by a hook)
case("rec.rebind", function (it)
  local function f (n)
    if n <= 1 then return 1 end
    return f(n - 1) + f(n - 2) + 1
  end
  local g = f
  local r1 = g(15)
  f = function (n) return -n end
  local r2 = g(15)
  f = g
  local r3 = g(15)
  local cnt = 0
  debug.sethook(function ()
    cnt = cnt + 1
    if cnt == 20 then f = function (n) return 1000 end end
  end, "", 7)
  local r4 = g(14)
  debug.sethook()
  f = g
  return r1, r2, r3, r4, cnt
end)

-- hooks set before the call: compiled code never runs with them
case("rec.hooks", function (it)
  local calls, count = 0, 0
  debug.sethook(function (ev)
    if ev == "call" then calls = calls + 1 else count = count + 1 end
  end, "c", 100)
  local r = fib(12)
  debug.sethook()
  return r, calls, count
end)

-- runaway recursion: same error, traceback and depth as stock
local function inf (n)
  return inf(n + 1) + 1
end
local function overflow (it)
  local depth
  local ok, msg = xpcall(inf, function (m)
    local lo, hi = 1, 1   -- deepest level (binary search: getinfo is O(level))
    while debug.getinfo(hi, "l") do lo, hi = hi, hi * 2 end
    while hi - lo > 1 do
      local mid = (lo + hi) // 2
      if debug.getinfo(mid, "l") then lo = mid else hi = mid end
    end
    depth = lo
    return debug.traceback(m, 1)
  end, 1)
  return ok, msg, depth, collectgarbage("count") > 0
end
print("rec.overflow", overflow(1))
print("rec.overflow2", overflow(2))

local function deep (n, k)
  if n == 0 then return k end
  return deep(n - 1, k + n) - 1
end
case("rec.deep_coroutine", function (it)
  local co = coroutine.wrap(function (n) return deep(n, 0), deep(n * 2, 1) end)
  return co(2000 + it)
end)
