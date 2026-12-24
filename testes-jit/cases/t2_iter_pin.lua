-- Tier 2: the iterators of these loops are inlined.
-- decide: inlined: compiled 6,
local N = 200
local function values (t) local i = 0; return function () i = i + 1; return t[i] end end
local function step (n, i) if i < n then return i + 1, i end end
local t = { 1.5, 2.5, 3.5 }
local function a () local s = 0; for v in values(t) do s = s + v end return s end
local function b () local s = 0; for i, j in step, 9, 0 do s = s + i * j end return s end
for _ = 1, N do a(); b() end
print(a(), b())
