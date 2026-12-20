-- from jitdiff_cases.lua (design-semantics); run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
gx = nil
local up = nil
case("err.concat", function() local t = {}; return "a" .. t end)
