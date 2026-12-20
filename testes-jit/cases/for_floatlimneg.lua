-- from jitdiff_cases.lua (design-semantics); run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
gx = nil
local up = nil
local mi, ma = math.mininteger, math.maxinteger
local function loopsum(a, b, c)
  local n, s, last = 0, 0, nil
  for v = a, b, c do n = n + 1; s = s + v; last = v; if n > 50 then break end end
  return n, s, last, math.type(last)
end
case("for.floatlimneg", function() return loopsum(1, -1e300, -1) end)
