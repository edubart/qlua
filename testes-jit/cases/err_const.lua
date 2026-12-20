-- from jitdiff_cases.lua (design-semantics); run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
gx = nil
local up = nil
case("err.const", function() return ("x") & 1 end)
