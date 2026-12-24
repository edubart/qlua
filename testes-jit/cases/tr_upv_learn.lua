-- tier 2: what the upvalue of an inlined callee gives is learned when it changes, as
-- of other loads: a version for each type, not an exit each time (t2.upv.learn)
-- decide: compiled 10
local function show(...) print(...) end
local function counter () local v = 1; return function () return v end, function (x) v = x end end
local get, set = counter()
local function run (n) local s = 0.0; for i = 1, n do s = s + get() * 0.5 end return s end
for _, x in ipairs{1, 2.5, 3, 0.5, "4"} do set(x); show(run(700)) end
set({}); show(pcall(run, 3))

