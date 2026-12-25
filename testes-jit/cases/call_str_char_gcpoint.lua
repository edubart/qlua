-- string.char(c) (CALL__ichar) and one-byte
-- results of the string library (string.sub, ...) are GC points, as
-- 'lua_pushlstring' in stock Lua: a loop whose only GC point is such a
-- call runs pending finalizers inside the loop, not after it
collectgarbage("incremental")
local t = {}
local function loop (name, f)
  setmetatable({}, {__gc = function () print(name, "finalized") end})
  local base = #t
  for i = 1, 200000 do t[base + i] = i; f(i) end
  print(name, "loop done")
end
for round = 1, 3 do
  local s = "abc"
  loop("char", function (i) local c = string.char(66); return c end)
  loop("sub", function (i) local c = s:sub(2, 2); return c end)
  loop("rep", function (i) local c = string.rep("x", 1); return c end)
  loop("lower", function (i) local c = string.lower("Q"); return c end)
  t = {}
  collectgarbage()
end
