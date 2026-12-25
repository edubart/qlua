-- integers and objects as keys, in hash parts of every small size
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("hash.mod", function()
  local sum = 0
  for size = 1, 9 do
    local t, o, ks = {}, {}, {}
    for i = 1, 1 << (size - 1) do
      ks[i] = (i * 0x9E3779B1) % (i % 7 == 0 and 1 << 40 or 1 << 31) - i % 3
      o[i] = {}
      t[ks[i]] = i; t[o[i]] = -2 * i
    end
    for r = 1, 3 do
      for i = 1, #ks do
        assert(t[ks[i]] == i and t[o[i]] == -2 * i)
        sum = sum + t[ks[i]] + t[o[i]]
      end
      for i = 1, #ks do assert(t[ks[i] + (1 << 41)] == nil) end
    end
  end
  return sum
end)
