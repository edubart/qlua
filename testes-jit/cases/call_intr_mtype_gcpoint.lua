-- math.type(v) (the math builtin of CALL__itype) is a GC point, as
-- 'lua_pushstring' in stock Lua: a loop whose only GC point is that call
-- runs pending finalizers inside the loop, not after it (a non-number
-- gives nil: no GC point); in a region a list that grows leaves it when a
-- collection is due (t2.grow.gc)
collectgarbage("incremental")
local t = {}
local function loop (name, f)
  setmetatable({}, {__gc = function () print(name, "finalized") end})
  local base = #t
  for i = 1, 200000 do t[base + i] = i; f(i) end
  print(name, "loop done")
end
for round = 1, 3 do
  loop("mtype", function (i) local c = math.type(i); return c end)
  loop("mtypetab", function (i) local c = math.type(t); return c end)
  t = {}
  collectgarbage()
end
