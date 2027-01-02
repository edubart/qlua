local function sieve(m)
  local flags = {}
  for i = 1, m do flags[i] = true end
  local count = 0
  for i = 2, m do
    if flags[i] then
      for j = i + i, m, i do flags[j] = false end
      count = count + 1
    end
  end
  return count
end

local n = tonumber(arg[1])
for i = 0, 2 do
  local m = 10000
  for _ = 1, n - i do m = m * 2 end
  print(string.format("Primes up to %8d %8d", m, sieve(m)))
end
