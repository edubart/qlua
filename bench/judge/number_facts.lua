--@ numeric small=365
-- Prints facts about a list of integers: factorisation, divisor sums, totient,
-- primitive roots, and the continued fraction of the square root.

local howMany = tonumber(arg and arg[1]) or 20000

local function gcd(a, b)
  while b ~= 0 do a, b = b, a % b end
  return a
end

-- moduli stay under 2^26 so the products are exact
local function powmod(base, exp, m)
  local result = 1
  base = base % m
  while exp > 0 do
    if exp % 2 == 1 then result = result * base % m end
    base = base * base % m
    exp = math.floor(exp / 2)
  end
  return result
end

local smallPrimes = {}
do
  local composite = {}
  for i = 2, 200 do
    if not composite[i] then
      smallPrimes[#smallPrimes + 1] = i
      for k = i * i, 200, i do composite[k] = true end
    end
  end
end

local function isPrime(n)
  if n < 2 then return false end
  for i = 1, 6 do
    if n % smallPrimes[i] == 0 then return n == smallPrimes[i] end
  end
  local d, r = n - 1, 0
  while d % 2 == 0 do d, r = math.floor(d / 2), r + 1 end
  for _, a in ipairs({ 2, 3, 5 }) do
    local x = powmod(a, d, n)
    if x ~= 1 and x ~= n - 1 then
      local witness = true
      for _ = 1, r - 1 do
        x = x * x % n
        if x == n - 1 then witness = false; break end
      end
      if witness then return false end
    end
  end
  return true
end

local function findDivisor(n)
  for c = 1, 20 do
    local x, y, d = 2, 2, 1
    while d == 1 do
      x = (x * x + c) % n
      y = (y * y + c) % n
      y = (y * y + c) % n
      d = gcd(math.abs(x - y), n)
    end
    if d ~= n then return d end
  end
  error("no divisor found for " .. string.format("%d", n))
end

local function factorize(n)
  local primes = {}
  local function split(m)
    if m == 1 then return end
    if isPrime(m) then primes[#primes + 1] = m; return end
    for i = 1, 10 do
      local p = smallPrimes[i]
      if m % p == 0 then
        primes[#primes + 1] = p
        return split(math.floor(m / p))
      end
    end
    local d = findDivisor(m)
    split(d)
    split(math.floor(m / d))
  end
  split(n)
  table.sort(primes)
  local out = {}
  for _, p in ipairs(primes) do
    local last = out[#out]
    if last and last.p == p then last.e = last.e + 1 else out[#out + 1] = { p = p, e = 1 } end
  end
  return out
end

local function multiplicative(factors, f)
  local r = 1
  for _, t in ipairs(factors) do r = r * f(t.p, t.e) end
  return r
end

local function sigma(factors)
  return multiplicative(factors, function(p, e)
    local s = 1
    for _ = 1, e do s = s * p + 1 end
    return s
  end)
end

local function totient(factors)
  return multiplicative(factors, function(p, e)
    local v = p - 1
    for _ = 2, e do v = v * p end
    return v
  end)
end

local function primitiveRoot(p)
  local parts = factorize(p - 1)
  for g = 2, p - 1 do
    local ok = true
    for _, t in ipairs(parts) do
      if powmod(g, math.floor((p - 1) / t.p), p) == 1 then ok = false; break end
    end
    if ok then return g end
  end
  return 1
end

local function surdPeriod(n)
  local root = math.floor(math.sqrt(n))
  if root * root == n then return 0 end
  local m, d, a, period = 0, 1, root, 0
  repeat
    m = d * a - m
    d = math.floor((n - m * m) / d)
    a = math.floor((root + m) / d)
    period = period + 1
  until a == 2 * root or period >= 400
  return period
end

local function show(n, factors)
  local parts = {}
  for _, t in ipairs(factors) do
    parts[#parts + 1] = t.e > 1 and string.format("%d^%d", t.p, t.e) or string.format("%d", t.p)
  end
  return string.format("%d = %s", n, table.concat(parts, " * "))
end

local x, check = 12345, 0
local primesSeen, abundant, longest, longestN, richest = 0, 0, 0, 0, nil
for _ = 1, howMany do
  x = (x * 1103 + 12289) % 16777213
  local n = x + 2
  local factors = factorize(n)
  local s, t = sigma(factors), totient(factors)
  if s > 2 * n then abundant = abundant + 1 end
  if #factors == 1 and factors[1].e == 1 then
    primesSeen = primesSeen + 1
    check = (check + primitiveRoot(n)) % 1000000007
  end
  local period = surdPeriod(n)
  if period > longest then longest, longestN = period, n end
  if not richest or #factors > #richest.factors then richest = { n = n, factors = factors } end
  check = (check * 31 + s + t + period) % 1000000007
end

print(show(richest.n, richest.factors))
print(string.format("primes %d abundant %d longest period %d for %d", primesSeen, abundant, longest, longestN))
print(string.format("checksum %d", check))
