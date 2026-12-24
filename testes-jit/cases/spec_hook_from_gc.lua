-- A hook installed by a finalizer that runs inside a GC step of compiled
-- code (NEWTABLE's checkGC, no poll afterwards): the very next call, to a
-- compiled Lua function or to an intrinsic C function (math.floor), must
-- raise its call event (mutants t1.entry.hook, t1.im.hook).  Prints
-- only timing-independent facts: calls made with the hook on whose call
-- event was missed (must be 0), and whether the hook ever fired.
local hooked, seenf, seenfl, missf, missfl, nhook = false, false, false, 0, 0, 0
local function f(x)
  if hooked and not seenf then missf = missf + 1 end
  seenf = false
  return x + 1
end
local floor = math.floor
sink = false
local function hook()
  local fn = debug.getinfo(2, "f").func
  if fn == f then seenf = true elseif fn == floor then seenfl = true end
  nhook = nhook + 1
end
local function arm()
  setmetatable({}, {__gc = function()
    if not hooked then hooked = true; debug.sethook(hook, "c") end
  end})
end
local function g(n)
  local s = 0
  for i = 1, n do
    local t = {i, i}; sink = t      -- allocation: GC steps, finalizers
    s = s + f(i)                    -- compiled Lua callee
    local t2 = {i}; sink = t2
    seenfl = false
    s = s + floor(i / 3)            -- intrinsic C callee
    if hooked and not seenfl then missfl = missfl + 1 end
  end
  return s
end
for round = 1, 6 do
  arm()
  print(round, g(20000), "missed f", missf, "missed floor", missfl, "hooked", hooked, nhook > 0)
  debug.sethook(); hooked = false
end
