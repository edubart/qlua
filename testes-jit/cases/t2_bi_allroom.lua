-- the room of all builtins of a region is checked once, for the one with the most
-- callees around it, also when that one never runs; what is missing is made at
-- the exit, or every entry would leave (from the 1000th on, T2_LACKS;
-- pinned: 85257 entries without it)
-- decide: entries 3543;
local floor, max, sqrt = math.floor, math.max, math.sqrt
local function d3 (x) return max(x, 3, 1, 2, 4) end
local function d2 (x) if x < 0 then return d3(x) + 1 end return x end
local function d1 (x) return d2(x) + floor(x / 3) end
local function run (n)
  local s = 0
  for i = 1, n do
    s = s + d1(i) + floor(i / 7)
    if s < 0 then s = max(s, d1(-i), 5) end
  end
  return s
end
local s = 0
for i = 1, 40 do s = s + run(300) end
print(s)
-- few CallInfos and little stack: new coroutines, and after collections
for i = 1, 20 do
  local co = coroutine.wrap(function (n)
    local r = run(n)
    collectgarbage(); collectgarbage()
    return r + run(n) + sqrt(16)
  end)
  s = s + co(100 + i)
end
print(s)
-- near the end of a deep stack
local function deep (n) if n == 0 then return run(200) end local r = deep(n - 1); return r end
for i = 1, 60 do s = s + deep(i * 3) end
print(s)
