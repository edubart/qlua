-- tier 2: a library that grows, or whose function changes, after the loop was
-- compiled: the next version looks where the functions are now, and only the place
-- that failed does without (TRGuard.nc2; recover.sh counts the entries).  With
-- 'math.floor' looked up in two steps the leaves are too little for a region, and
-- the loop has a third version.
-- decide: compiled 13, rejected 2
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
