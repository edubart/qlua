--@ numeric small=40
-- Factors a run of consecutive integers just below 2^39: trial division by
-- small primes, Miller-Rabin to recognise primes, Pollard's rho (Brent's
-- variant) for what remains. Products stay exact by multiplying in 13-bit digits.

local count = tonumber(arg and arg[1]) or 4500
local floor = math.floor

local DIGIT = 8192

local function mulmod(a, b, m)
  local low = b % DIGIT
  b = (b - low) / DIGIT
  local mid = b % DIGIT
  local high = (b - mid) / DIGIT
  local r = a * high % m
  r = (r * DIGIT + a * mid) % m
  return (r * DIGIT + a * low) % m
end

local function powmod(base, e, m)
  local result = 1
  base = base % m
  while e > 0 do
    if e % 2 == 1 then result = mulmod(result, base, m) end
    base = mulmod(base, base, m)
    e = floor(e / 2)
  end
  return result
end

local function gcd(a, b)
  while b ~= 0 do a, b = b, a % b end
  return a
end

local SMALL = {}
for i = 2, 200 do
  local prime = true
  for _, p in ipairs(SMALL) do
    if i % p == 0 then prime = false break end
  end
  if prime then SMALL[#SMALL + 1] = i end
end

-- These bases decide correctly for every n below 3.4e14.
local WITNESSES = { 2, 3, 5, 7, 11, 13, 17 }

local function is_prime(n)
  if n < 2 then return false end
  for _, p in ipairs(SMALL) do
    if n % p == 0 then return n == p end
  end
  if n < 199 * 199 then return true end
  local d, s = n - 1, 0
  while d % 2 == 0 do d, s = d / 2, s + 1 end
  for _, a in ipairs(WITNESSES) do
    local x = powmod(a, d, n)
    if x ~= 1 and x ~= n - 1 then
      local composite = true
      for _ = 2, s do
        x = mulmod(x, x, n)
        if x == n - 1 then composite = false break end
      end
      if composite then return false end
    end
  end
  return true
end

local function rho(n, c)
  local y, g, r, q = 2, 1, 1, 1
  local x, ys
  repeat
    x = y
    for _ = 1, r do y = (mulmod(y, y, n) + c) % n end
    local k = 0
    repeat
      ys = y
      for _ = 1, math.min(32, r - k) do
        y = (mulmod(y, y, n) + c) % n
        q = mulmod(q, math.abs(x - y), n)
      end
      g = gcd(q, n)
      k = k + 32
    until k >= r or g > 1
    r = r * 2
  until g > 1
  if g == n then      -- overshot: repeat the last batch one step at a time
    repeat
      ys = (mulmod(ys, ys, n) + c) % n
      g = gcd(math.abs(x - ys), n)
    until g > 1
  end
  return g
end

local function split(n, factors)
  if n == 1 then return end
  if is_prime(n) then
    factors[#factors + 1] = n
    return
  end
  local c, d = 1, nil
  repeat
    d = rho(n, c)
    c = c + 1
  until d ~= n
  split(d, factors)
  split(n / d, factors)
end

local function factor(n)
  local factors = {}
  for _, p in ipairs(SMALL) do
    while n % p == 0 do
      factors[#factors + 1] = p
      n = n / p
    end
  end
  split(n, factors)
  table.sort(factors)
  return factors
end

local first = 2 ^ 39 - 1 - count
local primes, total, checksum, hardest, hardest_least = 0, 0, 0, 0, 0
for n = first, first + count - 1 do
  local factors = factor(n)
  local product = 1
  for _, p in ipairs(factors) do
    if not is_prime(p) then error("composite factor") end
    product = product * p
    checksum = (checksum * 37 + p) % 1000000007
  end
  if product ~= n then error("wrong product") end
  if #factors == 1 then primes = primes + 1 end
  if #factors > 1 and factors[1] > hardest_least then
    hardest, hardest_least = n, factors[1]
  end
  total = total + #factors
end

print(string.format("%d numbers from %d: %d primes, %d prime factors", count, first, primes, total))
print(string.format("largest least factor %d (of %d), checksum %d", hardest_least, hardest, checksum))
