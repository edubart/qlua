-- type(v) and getmetatable(v) are GC points, as 'lua_pushstring'
-- in stock Lua: a loop whose only GC point is that call runs pending
-- finalizers inside the loop, not after it
collectgarbage("incremental")
local t = {}
local function loop (name, f)
  setmetatable({}, {__gc = function () print(name, "finalized") end})
  local base = #t
  for i = 1, 200000 do t[base + i] = i; f(i) end
  print(name, "loop done")
end
for round = 1, 3 do
  loop("type", function (i) local c = type(i); return c end)
  loop("typetab", function (i) local c = type(t); return c end)
  t = {}
  collectgarbage()
  local one = "1"
  loop("concat", function (i) local c = one .. one; return c end)
  t = {}
  collectgarbage()
  loop("getmetatable", function (i) local c = getmetatable(""); return c end)
  t = {}
  collectgarbage()
end
