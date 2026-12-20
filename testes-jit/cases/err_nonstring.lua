-- from jitdiff_cases.lua (design-semantics); run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
gx = nil
local up = nil
case("err.nonstring", function() local ok, e = pcall(error, {code = 1}); return ok, type(e), e.code end)
