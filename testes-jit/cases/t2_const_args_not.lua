-- arguments of inlined functions that look like constants and are none ('argk')
local N = 400
local function add (x, k) return x + k end
local function add3 (x, y, k) return x + y * k end
local function pick (n) local s = 0
  for i = 1, n do
    s = s * 0.5 + add(i, i % 3 == 0 and 5 or 9)
    s = s + add3(i, 4, i % 2 == 0 and i or 2)               -- (a jump behind it)
    s = s + add3(i, i % 5 == 0 and 8 or 3, 6)
    s = s + add(i, (i % 7 == 0 and 1 or nil) or 20)
  end return s end
print(pick(N))
local function jump (n) local s = 0
  for i = 1, n do s = s * 0.5 + add(i, i % 3 == 0 and i or (i % 3 == 1 and 5) or 9)
    s = s + add3(i % 2 == 0 and 3 or i, i % 4 == 1 and i or i % 4 == 2 and 50 or 60, 2) end
  return s end
print(jump(N))
-- the function sets it
local function count (x, k) while x > 0 do k = k + 1; x = x - 100 end x = 0 - x; return x + k + (k < 3 and 1 or 0) end
local function set (n) local s = 0 for i = 1, n do s = s + count(i, 1) end return s end
print(set(N))
-- a function in it does
local function upv (x, k) local function f () k = k + x end f() return k + 1 end
local function ups (n) local s = 0 for i = 1, n do s = s * 0.5 + upv(i, 10) end return s end
print(ups(N))
-- no such argument, but its slot had a number before
local function opt (x, k) if x % 2 == 0 then return x end return k and k + x or -x end
local function none (n) local s = 0
  for i = 1, n do s = s * 0.5 + add3(i, 5, 6) + opt(i) end return s end
print(none(N))
local function nok (x, k) if x < 395 then return x end return x + k end
print(pcall(function () local s = 0
  for i = 1, N do local t = {i, 5, 6, 7}; s = s + nok(i) + #t end return s end))
-- arguments elsewhere: '...', a tail call, '__call', pcall
local function va (x, k, ...) return x + k * select("#", ...) end
local function tail (x, a, b) return add3(b, x, a) end
local obj = setmetatable({}, {__call = function (self, x, k) return x * k end})
local function moved (n) local s = 0
  for i = 1, n do
    s = s * 0.5 + va(i, 3, 4, 5) + tail(i, 7, 8) + obj(i, 9) + select(2, pcall(add, i, 11))
  end return s end
print(moved(N))
-- a recursion gives itself another one
local function deep (x, k) if x <= 0 then return k + 1 end return deep(x - 1, k + 2) + 1 end
local function rec (x, k) if x == 0 then return k end return 1 + rec(x - 1, k + k) end
local function level (n) local s = 0 for i = 1, n do s = s + deep(i % 4, 3) + rec(i % 5, 2) end return s end
print(level(N)); for i = 1, N do rec(4, 1) end print(rec(6, 1))
-- a call after it changes it from outside
local setlocal = debug.setlocal
local function outside (n, at) local s = 0
  for i = 1, n do s = s + add3(1, 77, #setlocal(1, at, i)) end return s end
print(outside(N, 8), outside(N, 9))
-- divisors 0 and -1
local function mod (x, k) return x % k end
local function idiv (x, k) return x // k end
local function by (n) local s = 0
  for i = 1, n do s = s + mod(i, -1) + idiv(i, -1) + mod(math.mininteger, -1) + idiv(math.mininteger, -1) end return s end
print(by(N))
print(pcall(function () local s = 0
  for i = 1, N do s = s + (i < 390 and i or mod(i, 0)) end return s end))
print(pcall(function () local s = 0
  for i = 1, N do s = s + (i < 390 and i or idiv(i, 0)) end return s end))
-- floats that are integers as operands of bit operations, and some that are none
local function band (x, k) return x & k end
local function bits (n) local s = 0
  for i = 1, n do s = s + band(i, 2^32 - 1) + (i | 0) + band(i, 7.0) end return s end
print(bits(N))
local function nobits (n) local s = 0
  for i = 1, n do s = s + (i < 390 and i or band(i, 2^70)) end return s end
print(pcall(nobits, N))
-- metamethods that change an argument from outside
local o = setmetatable({}, {__concat = function () setlocal(2, 7, 1000) return 2 end,
                            __bnot = function () setlocal(2, 7, 2000) return 3 end})
local function cat (n) local s = 0 for i = 1, n do s = s + add3(1, 5, o .. "") end return s end
local function bnot (n) local s = 0 for i = 1, n do s = s + add3(1, 5, ~o) end return s end
print(cat(N), bnot(N))
