-- native self-recursion shapes vs stock
local MX, MN = math.maxinteger, math.mininteger
local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
local function ack(m, n)
  if m == 0 then return n + 1 end
  if n == 0 then return ack(m - 1, 1) end
  return ack(m - 1, ack(m, n - 1))
end
local function tak(x, y, z)
  if y >= x then return z end
  return tak(tak(x - 1, y, z), tak(y - 1, z, x), tak(z - 1, x, y))
end
local function wrap(n, acc)         -- integer overflow wraparound
  if n <= 0 then return acc end
  return wrap(n - 1, acc * 3 + MX) + 1
end
local function big(n)               -- large constants (LOADK, EQK, ADDK)
  if n == 0 then return 0 end
  if n == 5000000000 then return 1 end
  return big(n - 1) + 4000000000 - 3999999999
end
local function alias(n)             -- self moved into a local
  local g = alias
  if n <= 1 then return 1 end
  local a = g(n - 1)
  local b = g(n - 2)
  return a + b + n
end
local function cmps(a, b, c, d)
  if a <= 0 then return b - c + d end
  local r = 0
  if a < b then r = r + 1 end
  if a <= b then r = r + 2 end
  if a == b then r = r + 4 end
  if a ~= c then r = r + 8 end
  if not (b > 3) then r = r + 16 end
  if b >= -3 then r = r + 32 end
  if c == 7 then r = r + 64 end
  if d == 123456789012 then r = r + 128 end
  return r + cmps(a - 1, c, d, b) * 2
end
for n = 0, 25 do io.write(fib(n), " ") end print()
for m = 0, 3 do for n = 0, 4 do io.write(ack(m, n), " ") end end print()
print(tak(18, 12, 6), tak(12, 8, 4))
for _, n in ipairs{0, 1, 5, 40, 63, 64, 100, 200} do print(wrap(n, MX), wrap(n, MN), wrap(n, -1)) end
print(big(300), big(5000000002))
for n = 0, 22 do io.write(alias(n), " ") end print()
for a = 0, 30, 3 do print(cmps(a, 3, 7, 123456789012), cmps(a, -3, MX, MN), cmps(a, MN, MX, 0)) end
-- non-integer first arguments: the tier-1 entry must refuse them
print(pcall(fib, 10.0)); print(pcall(fib, 2.5)); print(pcall(fib, "10")); print(pcall(fib, nil))
print(pcall(fib, {})); print(pcall(ack, 2, 3.0)); print(pcall(tak, 18, "12", 6))
print(pcall(wrap, 10, 0.5)); print(pcall(wrap, 10, "1"))
print(pcall(fib, 2^53)) -- float compare
-- the self upvalue rebound between outer calls
local function rf(n) if n < 2 then return n end return rf(n - 1) + rf(n - 2) end
local orig = rf
print(rf(20))
rf = function(n) return 100 end
print(orig(20), orig(1))
rf = orig
print(orig(20))
rf = 5
print(pcall(orig, 20))
rf = orig
-- several closures of one prototype, each with its own self upvalue
local function mk(k)
  local f
  f = function(n) if n <= 0 then return k end return f(n - 1) + k end
  return f
end
local f1, f2 = mk(1), mk(1000)
print(f1(50), f2(50), f1(200), f2(10))
local f3 = mk(7)
debug.upvaluejoin(f3, 1, f1, 1)  -- f3's self upvalue now holds f1
print(f3(10), f1(10))
-- extra and missing arguments at the outer call
print(pcall(fib, 15, "extra", {}), pcall(ack, 2))
-- deep: depth well above the native budget, then a GC with frames live
local function depth(n) if n == 0 then return 0 end return depth(n - 1) + 1 end
for _, n in ipairs{118, 119, 120, 121, 122, 239, 240, 241, 1000, 9000} do
  io.write(depth(n), " ")
end
print()
print(collectgarbage("step"), depth(10000))
