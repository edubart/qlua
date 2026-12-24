-- tier 2: a global of an inlined callee whose '_ENV' is a local of the function
-- that runs the region (debug.upvaluejoin), kept as a copy or in a register: the
-- slot is out of date (tm_bglobal, point t2.upv.frameglob).
local real = assert
local src = [[
local real = ...
local function leafof (e) local _ENV = e; return function (x) return (assert(x)) and val + x end end
local A, B = {assert = real, val = 1}, {assert = real, val = 100}
return function (...)                 -- (compiled after an iteration)
  local n, join = ...
  local f = leafof(A)
  local A, B = A, B
  local E = A
  if join then debug.upvaluejoin(f, 1, function () return E end, 1) end
  local s = 0.0
  for i = 1, n do
    s = s * 0.5 + f(i); s = s + i * 0.25
    E = B; s = s + f(i); E = A
  end
  return s
end]]
for r = 1, 3 do
  local run = load(src, "=f")(real)
  for w = 1, 5 do print(r, run(7)) end
  for n = 1, 9 do print(r, n, run(n, true)) end
end

-- the same with a function of the table that is not known when the code is
-- made: called, not only read (tm_bglobal of an inlined callee)
do
  local function neg1(x) return -x end
  local function neg2(x) return 1 - x end
  local function leafof(e) local _ENV = e; return function (x) return neg(x) end end
  local function run(n, join)
    local A, B = {neg = neg1, val = 1, a = 1}, {neg = neg2, val = 100, a = 1}
    local U, g = B, leafof(A)
    if join then debug.upvaluejoin(g, 1, function () return U end, 1) end
    local s = 0
    for i = 1, n do
      U = B; s = s * 0.5 + g(i)
      U = A; s = s + g(i); s = s + g(i)
    end
    return s
  end
  for r = 1, 3 do print("called", run(23, false), run(23, true)) end
end
