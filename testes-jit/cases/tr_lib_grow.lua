-- tier 2: a library that grows, or whose function changes, after the loop was
-- compiled: the next version looks where the functions are now, and only the place
-- that failed does without (TRGuard.nc2; recover.sh counts the entries).
-- decide: compiled 15, rejected 0
-- decide: inlined: compiled 8, entries 9
collectgarbage("stop")  -- (when the collector runs changes how much is compiled)
local function f1 (x) return math.floor(x * 0.5) end
local function f2 (x) return math.abs(x - 3) end
local function f3 (x) return math.max(x, 1.5) end
local function run (n)
  local s = 0.0
  for i = 1, n do s = s + f1(i + 0.5) + f2(i + 0.25) + f3(i + 0.5) end
  return s
end
for _ = 1, 3 do print(run(50)) end
for q = 1, 40 do math["ext" .. q] = function () end end
for _ = 1, 3 do print(run(50)) end
math.abs = function (x) return x * 2 end
for _ = 1, 3 do print(run(50)) end
