local function fannkuch(n)
  local perm, perm1, count = {}, {}, {}
  local max, sum, r, even = 0, 0, n, true
  for i = 1, n do perm1[i] = i; count[i] = 0 end
  while true do
    while r ~= 1 do
      count[r] = r
      r = r - 1
    end
    for i = 1, n do perm[i] = perm1[i] end
    local flips = 0
    local k = perm[1]
    while k ~= 1 do
      local i, j = 1, k
      while i < j do
        perm[i], perm[j] = perm[j], perm[i]
        i = i + 1
        j = j - 1
      end
      flips = flips + 1
      k = perm[1]
    end
    if flips > max then max = flips end
    if even then sum = sum + flips else sum = sum - flips end
    while true do
      if r == n then return sum, max end
      local first = perm1[1]
      for i = 1, r do perm1[i] = perm1[i + 1] end
      perm1[r + 1] = first
      count[r + 1] = count[r + 1] - 1
      if count[r + 1] > 0 then break end
      r = r + 1
    end
    even = not even
  end
end

local n = tonumber(arg[1])
local sum, max = fannkuch(n)
print(string.format("%d\nPfannkuchen(%d) = %d", sum, n, max))
