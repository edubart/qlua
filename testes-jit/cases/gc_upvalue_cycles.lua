-- cycles through open upvalues of suspended, finished and closed coroutines,
-- made in hot loops: what a full collection leaves must be as in stock
collectgarbage("stop")
local W = setmetatable({}, {__mode = "k"})
local fin = 0
local function count() local n = 0; for _ in pairs(W) do n = n + 1 end return n end
local function obj(i) local o = setmetatable({i}, {__gc = function() fin = fin + 1 end}); W[o] = true; return o end
local shapes = {
  function(i)  -- the thread holds itself through an upvalue of its frame
    local co; co = coroutine.create(function() local x, me = obj(i), co; local f = function() return x, me end; W[f] = true; me = {f, x, me}; coroutine.yield(f); return f end)
    coroutine.resume(co); W[co] = true end,
  function(i)  -- a closure outside keeps the upvalue, not the thread
    local co = coroutine.create(function() local x = obj(i); coroutine.yield(function(v) if v then x = v end return x end) end)
    local _, f = coroutine.resume(co); W[co] = true; f(obj(i)); return f end,
  function(i)  -- finished: closed upvalues
    local co = coroutine.create(function() local x = obj(i); return function(v) if v then x = v end return x end end)
    local _, f = coroutine.resume(co); W[co] = true; f({co, f, obj(i)}) end,
  function(i)  -- closed with an error pending
    local co = coroutine.create(function() local x = obj(i); local f = function() return x end; x = {f, x}; W[f] = true; error(f) end)
    coroutine.resume(co); coroutine.close(co); W[co] = true end,
  function(i)  -- two threads that hold each other's variables
    local g, h
    local a = coroutine.create(function() local x = obj(i); g = function(v) x = v end; coroutine.yield(); return x end)
    local b = coroutine.create(function() local y = obj(i); h = function(v) y = v end; coroutine.yield(); return y end)
    coroutine.resume(a); coroutine.resume(b); g({b, h}); h({a, g}); W[a] = true; W[b] = true end,
}
for _, mode in ipairs{"incremental", "generational"} do
  collectgarbage(mode); collectgarbage("stop")
  for s, f in ipairs(shapes) do
    local keep = {}
    for r = 1, 4 do
      for i = 1, 40 do keep[i % 5 + 1] = f(i) or false end
      local before = count()
      collectgarbage(); local a = count(); collectgarbage()
      local v = 0; for j = 1, 5 do if keep[j] then v = v + keep[j]()[1] end end
      print(mode, s, before, a, count(), fin, v)
    end
  end
end
