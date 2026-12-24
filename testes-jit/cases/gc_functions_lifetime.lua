-- Functions made by 'load', inlined into hot loops of others and of
-- suspended coroutines, then dropped: when each is collected (a weak table
-- tells) must be as in stock, with new ones at the same addresses, and with
-- functions that a finalizer replaces while the loop that inlined them runs.
collectgarbage("incremental"); collectgarbage("stop")
local alive = setmetatable({}, {__mode = "k"})
local function count() local n = 0; for _ in pairs(alive) do n = n + 1 end return n end
local function leaf(k)
  local f = load("local k = ...; return function(o, x) return o.v * k + x end")(k)
  alive[f] = true; return f
end
local LOOP = "local cg, yield = ...; return function(f, o, n, every) local s = 0; " ..
  "for i = 1, n do s = s + f(o, i); if i % every == 0 then yield(s); cg() end end return s end"
local function loop(y) local f = load(LOOP)(collectgarbage, y); alive[f] = true; return f end
local nop = function() end

-- the callee dies, or both do; the next has another constant
local keep = loop(nop)
for i = 1, 60 do
  local f, o = leaf(i), {v = i}
  local g = i % 2 == 0 and keep or loop(nop)
  local a = g(f, o, 40, 13)
  f, g = nil, nil; collectgarbage()
  if i % 10 == 0 then print(i, a, count()) end
end

-- many suspended loops, each the only owner of what it runs
local cos = {}
for i = 1, 20 do
  cos[i] = coroutine.wrap(function() return "end", loop(coroutine.yield)(leaf(i), {v = i}, 200, 7) end)
end
for r = 1, 40 do
  for i = 1, 20 do
    if cos[i] then
      local s, e = cos[i]()
      if s == "end" then print(i, e); cos[i] = nil
      elseif r == 10 and i % 3 == 0 then cos[i] = nil end
    end
  end
  if r % 8 == 0 then collectgarbage(); print("alive", count()) end
end

-- finalizers replace the function (a local, an upvalue, a field, a method)
-- and drop the old one inside the loop that inlined it
local up, obj = leaf(1), {v = 2}
local cls = {}; cls.__index = cls; cls.m = leaf(1)
local inst = setmetatable({v = 3}, cls)
local k = 1
local function arm()
  setmetatable({}, {__gc = function()
    k = k + 1; up = leaf(k); cls.m = leaf(k * 2); obj = {v = k}
  end})
end
local function hot(n)
  local s, t = 0, {}
  for i = 1, n do
    s = s + up(obj, i) + inst:m(i)
    if i % 11 == 0 then arm(); collectgarbage(); t[#t + 1] = s end
    s = s + up(obj, i) - inst:m(i)
  end
  return s, #t
end
for _ = 1, 30 do hot(25) end
print(hot(100)); print(k, count())
up, cls.m, inst, keep = nil, nil, nil, nil
collectgarbage(); collectgarbage(); print("alive", count())
