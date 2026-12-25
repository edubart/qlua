--@ numeric small=900
-- The factorial number system: unrank permutations of 16 items, rank them back,
-- add ranks digit by digit, and count inversions and cycles on the way.
local count = tonumber(arg and arg[1]) or 70000

local floor = math.floor
local K = 16

local radix = {}
local factorial = 1
for i = 1, K do
  radix[i] = i          -- digit i (from the right) is in 0 .. i-1
  factorial = factorial * i
end

local function toDigits(value)
  local digits = {}
  for i = 1, K do
    local r = radix[i]
    digits[i] = value % r
    value = floor(value / r)
  end
  return digits
end

local function fromDigits(digits)
  local value = 0
  for i = K, 1, -1 do
    value = value * radix[i] + digits[i]
  end
  return value
end

local function addDigits(a, b)
  local sum, carry = {}, 0
  for i = 1, K do
    local d = a[i] + b[i] + carry
    local r = radix[i]
    if d >= r then
      d, carry = d - r, 1
    else
      carry = 0
    end
    sum[i] = d
  end
  return sum   -- modulo K!
end

local function unrank(digits)
  local pool = {}
  for i = 1, K do pool[i] = i end
  local perm = {}
  for i = K, 1, -1 do
    perm[#perm + 1] = table.remove(pool, digits[i] + 1)
  end
  return perm
end

local function rank(perm)
  local digits = {}
  for pos = 1, K do
    local smaller, x = 0, perm[pos]
    for later = pos + 1, K do
      if perm[later] < x then smaller = smaller + 1 end
    end
    digits[K - pos + 1] = smaller
  end
  return digits
end

local function cycles(perm)
  local seen, n = {}, 0
  for i = 1, K do
    if not seen[i] then
      n = n + 1
      local j = i
      repeat
        seen[j] = true
        j = perm[j]
      until seen[j]
    end
  end
  return n
end

local state = 1
local function randomRank()
  state = state * 48271 % 2147483647
  local high = state
  state = state * 48271 % 2147483647
  return (high * 65536 + state % 65536) % factorial
end

local inversions, cycleTotal, acc, check = 0, 0, toDigits(0), 0
local expected = 0
for n = 1, count do
  local value = randomRank()
  local digits = toDigits(value)
  local perm = unrank(digits)
  local back = rank(perm)
  if fromDigits(back) ~= value then error("round trip failed at " .. n) end

  local parity = 0
  for i = 1, K do parity = parity + back[i] end
  inversions = inversions + parity
  local c = cycles(perm)
  cycleTotal = cycleTotal + c
  -- sign of a permutation two ways
  if parity % 2 ~= (K - c) % 2 then error("parity mismatch") end

  acc = addDigits(acc, digits)
  expected = (expected + value) % factorial
  check = (check * 17 + perm[1] * 256 + perm[K]) % 1000000007
end
if fromDigits(acc) ~= expected then error("mixed radix addition") end

print(string.format("permutations %d inversions %d cycles %d", count, inversions, cycleTotal))
print(string.format("sum mod %d! = %.0f", K, expected))
print("digits " .. table.concat(acc, ":"))
print(string.format("check %d", check))
