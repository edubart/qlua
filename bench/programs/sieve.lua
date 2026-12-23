--@ numeric small=15000
-- Sieve of Eratosthenes, repeated several times.
-- Stresses: array writes of booleans, numeric for-loops with step.

local N = tonumber(arg and arg[1]) or 1000000

local function sieve(limit)
  local is_composite = {}
  for i = 1, limit do
    is_composite[i] = false
  end
  local i = 2
  while i * i <= limit do
    if not is_composite[i] then
      for j = i * i, limit, i do
        is_composite[j] = true
      end
    end
    i = i + 1
  end
  local count = 0
  for k = 2, limit do
    if not is_composite[k] then
      count = count + 1
    end
  end
  return count
end

local total = 0
local last = 0
for _ = 1, 36 do
  last = sieve(N)
  total = total + last
end

-- A few smaller sieves as a sanity mix.
local small = 0
for n = 10, 1000, 10 do
  small = small + sieve(n)
end

print(string.format("sieve %d %d %d", last, total, small))
