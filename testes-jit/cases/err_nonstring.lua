local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.nonstring", function() local ok, e = pcall(error, {code = 1}); return ok, type(e), e.code end)
