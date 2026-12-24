--@ numeric small=25
-- Arbitrary-precision natural numbers stored as arrays of base-10^7 limbs,
-- least significant first. Implements addition, schoolbook multiplication,
-- multiplication by a small number and decimal conversion, and uses them to
-- compute a factorial, a power by repeated squaring and a Fibonacci number.
-- The checksum is built from the decimal digit sums.

local N = tonumber(arg and arg[1]) or 320

local BASE = 10000000
local floor = math.floor

local function from_int(n)
  local r = {}
  repeat
    r[#r + 1] = n % BASE
    n = floor(n / BASE)
  until n == 0
  return r
end

local function add(a, b)
  local r = {}
  local carry = 0
  for i = 1, math.max(#a, #b) do
    local s = (a[i] or 0) + (b[i] or 0) + carry
    if s >= BASE then
      r[i] = s - BASE
      carry = 1
    else
      r[i] = s
      carry = 0
    end
  end
  if carry > 0 then r[#r + 1] = carry end
  return r
end

local function mul_small(a, m)
  local r = {}
  local carry = 0
  for i = 1, #a do
    local p = a[i] * m + carry
    r[i] = p % BASE
    carry = floor(p / BASE)
  end
  while carry > 0 do
    r[#r + 1] = carry % BASE
    carry = floor(carry / BASE)
  end
  return r
end

local function mul(a, b)
  local na, nb = #a, #b
  local r = {}
  for i = 1, na + nb do r[i] = 0 end
  for i = 1, na do
    local ai = a[i]
    if ai ~= 0 then
      local carry = 0
      local k = i
      for j = 1, nb do
        local t = r[k] + ai * b[j] + carry
        carry = floor(t / BASE)
        r[k] = t - carry * BASE
        k = k + 1
      end
      while carry > 0 do
        local t = r[k] + carry
        carry = floor(t / BASE)
        r[k] = t - carry * BASE
        k = k + 1
      end
    end
  end
  while #r > 1 and r[#r] == 0 do r[#r] = nil end
  return r
end

local function tostr(a)
  local parts = { string.format("%d", a[#a]) }
  for i = #a - 1, 1, -1 do
    parts[#parts + 1] = string.format("%07d", a[i])
  end
  return table.concat(parts)
end

local function digit_sum(a)
  local s = 0
  for i = 1, #a do
    local limb = a[i]
    while limb > 0 do
      s = s + limb % 10
      limb = floor(limb / 10)
    end
  end
  return s
end

local function factorial(n)
  local r = from_int(1)
  for i = 2, n do
    r = mul_small(r, i)
  end
  return r
end

local function power(base, e)
  local result = from_int(1)
  local b = from_int(base)
  while e > 0 do
    if e % 2 == 1 then result = mul(result, b) end
    e = floor(e / 2)
    if e > 0 then b = mul(b, b) end
  end
  return result
end

local function fibonacci(n)
  local a, b = from_int(0), from_int(1)
  for i = 1, n do
    a, b = b, add(a, b)
  end
  return a
end

-- Known answers.
if tostr(power(2, 100)) ~= "1267650600228229401496703205376" then
  error("2^100")
end
if digit_sum(factorial(100)) ~= 648 then error("digit sum of 100!") end
if tostr(fibonacci(100)) ~= "354224848179261915075" then error("fib(100)") end
do
  local x, y, z = factorial(40), power(3, 70), fibonacci(150)
  if tostr(mul(x, y)) ~= tostr(mul(y, x)) then error("commutativity") end
  if tostr(mul(add(x, y), z)) ~= tostr(add(mul(x, z), mul(y, z))) then
    error("distributivity")
  end
end

local f = factorial(N * 20)                 -- (20N)!
local p = power(7, N * 100)                 -- 7^(100N)
local fib = fibonacci(N * 30)               -- F(30N)
local fp = mul(f, p)                        -- one large full product
local s = tostr(fp)

print(string.format("bigint fact_digits=%d fact_sum=%d pow_sum=%d fib_sum=%d prod_len=%d prod_sum=%d",
  #tostr(f), digit_sum(f), digit_sum(p), digit_sum(fib), #s, digit_sum(fp)))
