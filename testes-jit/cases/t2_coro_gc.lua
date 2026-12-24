-- tier 2: coroutines yielding between region runs, GC with array stores,
-- upvalues into a suspended coroutine, count hooks
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, ",") end
-- the same region in several coroutines, yielding between loop runs, with
-- types that differ per coroutine
local function worker(x0, n)
  local x = x0
  for r = 1, 3 do
    local i = 0
    while i < n do x = x * 2 + i; i = i + 1 end
    x = coroutine.yield(x) or x
  end
  return x
end
local cos = {}
for k = 1, 4 do cos[k] = coroutine.wrap(worker) end
local args = {1, 0.5, math.maxinteger, -0.0}
for r = 1, 4 do
  for k = 1, 4 do
    local ok, v = pcall(cos[k], args[k], 10)
    P(k, r, ok, v)
    if r == 2 then args[k] = (k % 2 == 0) and 3 or 2.25 end
  end
end
-- open upvalue into a suspended coroutine's stack read by a region
local getx
local co = coroutine.create(function()
  local x = 5
  getx = function() return x end
  local up = function() return x end
  while true do
    x = x + 0.5
    coroutine.yield()
    x = x // 1
    coroutine.yield()
  end
end)
local function readup(f, n) local s = 0; for i = 1, n do s = s + 1 end return s end
local fx
do
  coroutine.resume(co)
  local x_ref = getx
  fx = function(n) local s = 0; for i = 1, n do s = s + (getx and 0 or 0) end; return s end
end
local function sumup(n) local s = 0; local g = getx; for i = 1, n do s = s + 1 end; return s + g() end
for r = 1, 6 do P(sumup(10)); coroutine.resume(co) end
-- GC during a loop region writing collectable values to an array
local function churn(n)
  local t = {}
  for i = 1, n do t[i] = false end
  local src = {}
  for i = 1, n do src[i] = {i} end
  for k = 1, 5 do
    for i = 1, n do t[i] = src[i] end
    src = {}; for i = 1, n do src[i] = {i * k} end
    collectgarbage()
  end
  local s = 0; for i = 1, n do s = s + t[i][1] end
  return s
end
for r = 1, 3 do P(churn(200)) end
-- count hook set before the loop
local function hk(n) local s = 0.5; for i = 1, n do s = s * 1.0001 + i end return s end
local hits = 0
debug.sethook(function() hits = hits + 1 end, "", 7)
local v = hk(1000)
debug.sethook()
P(v, hits > 0)
print(table.concat(out, "\n"))
