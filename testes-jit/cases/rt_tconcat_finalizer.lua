-- table.concat array fast path: sizing the buffer allocates, that may run a
-- GC step, and the step may call a finalizer that changes the table. The
-- fast path used to trust what it had seen before that allocation: it read
-- the number 42 below as a string pointer (crash), or could copy a longer
-- string than it had room for. (M12 audit, ltablib.c 'concatarray')
-- The GC timing cannot be controlled from Lua: the amount of garbage
-- varies so that some finalizer runs inside the buffer allocation (this
-- loop crashed the old code in every JIT mode).
local t = {}
for i = 1, 200 do t[i] = string.rep("x", 20) end
local hits, during, seen42 = 0, 0, 0
local armed = false
local mt = {__gc = function () if armed then t[2] = 42 end; hits = hits + 1 end}
for it = 1, 20000 do
  t[2] = "ab"
  for j = 1, it % 7 do setmetatable({}, mt) end
  armed = true
  local h1 = hits
  local s = table.concat(t)
  armed = false
  if hits > h1 then during = during + 1 end
  if s:sub(21,22) == "42" then seen42 = seen42 + 1 end
end
print("done")
