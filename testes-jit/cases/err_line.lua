-- from jitdiff_cases.lua (design-semantics); run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
gx = nil
local up = nil
case("err.line", function(i)
  local a = 1
  local b = nil
  return a + b    -- line number must be this line
end)

