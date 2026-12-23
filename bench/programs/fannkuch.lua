--@ numeric small=7
-- Fannkuch-redux (Computer Language Benchmarks Game).
-- Stresses: small integer arrays, permutation generation, tight loops
-- with array element swaps.

local function fannkuch(n)
  local perm, perm1, count = {}, {}, {}
  local maxflips, checksum = 0, 0
  local sign = 1
  for i = 1, n do
    perm1[i] = i
    count[i] = 0
  end
  local r = n
  while true do
    -- copy the current permutation and count its flips
    for i = 1, n do
      perm[i] = perm1[i]
    end
    local flips = 0
    local k = perm[1]
    while k ~= 1 do
      -- reverse perm[1..k]
      local i, j = 1, k
      while i < j do
        perm[i], perm[j] = perm[j], perm[i]
        i = i + 1
        j = j - 1
      end
      flips = flips + 1
      k = perm[1]
    end
    if flips > maxflips then
      maxflips = flips
    end
    checksum = checksum + sign * flips

    -- next permutation (counting order of the classic algorithm)
    if sign == 1 then
      perm1[1], perm1[2] = perm1[2], perm1[1]
      sign = -1
    else
      perm1[2], perm1[3] = perm1[3], perm1[2]
      sign = 1
      local done = true
      for i = 3, n do
        local c = count[i]
        if c < i - 1 then
          count[i] = c + 1
          done = false
          break
        end
        if i == n then
          break
        end
        count[i] = 0
        -- rotate perm1[1..i+1] left by one
        local p1 = perm1[1]
        for j = 1, i do
          perm1[j] = perm1[j + 1]
        end
        perm1[i + 1] = p1
      end
      if done then
        return checksum, maxflips
      end
    end
  end
end

local n = tonumber(arg and arg[1]) or 9
-- Work grows ~10x per step of n: n = 10 is too slow for the suite's time
-- window and n = 9 too short, so the problem is solved a few times; every
-- run must agree. Known answers: n = 9 -> 8629 30, n = 10 -> 73196 38.
local runs = 6
local checksum, maxflips = fannkuch(n)
for _ = 2, runs do
  local c, m = fannkuch(n)
  if c ~= checksum or m ~= maxflips then
    error("fannkuch: inconsistent result")
  end
end
print(string.format("fannkuch %d %d", checksum, maxflips))
