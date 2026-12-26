-- decide: compiled 4,
-- 'tonumber' of integers and floats in turn is one version, not a check that fails
local m, sink = {1, 2.5, 3, 4.0}
local function f(n) for i = 1, n do sink = tonumber(m[i % 4 + 1]) end return sink end
print(f(1000), f(1001), f(20002), f(20003))
