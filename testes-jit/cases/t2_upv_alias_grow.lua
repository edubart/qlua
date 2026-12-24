-- Upvalue aliasing together with stack reallocation: a metamethod called in
-- the middle of a compiled loop joins (debug.upvaluejoin) the upvalue of an
-- inlined callee to a local of the running loop, before or after a deep
-- recursion moves the stack (so an open upvalue's address and 'base' change
-- under the region).  Callee through an upvalue (alias) and a direct child
-- of the loop function (child); also a write to the aliased local, a full
-- collection, and the same inside a coroutine (small stack).
-- From the review of jit-next (alias4.lua); see also t2_upv_alias.lua.
local src = [==[
local U = 1000.0
local function get(y) return U + y end
local join = debug.upvaluejoin
local function rec(n) if n == 0 then return 0 end return 1 + rec(n - 1) end
local D = 0
local function grow() D = D + 1; rec(311 * D % 9000) end
local hook
local mt = {__index = function(t, k) hook(k) return k + 0.0 end}
local function mk(n) local t = {}; for i = 1, n do t[i] = i + 0.0 end; t[n // 2] = nil; t[n // 2 + 7] = nil; return setmetatable(t, mt) end
local function alias(n, when, how)
  local x, z, s = 0.0, 5.0, 0.0
  local cx, cz = function() return x end, function() return z end
  local t = mk(n)
  join(get, 1, cz, 1)
  hook = function(k)
    if when == 1 then grow(); join(get, 1, cx, 1) elseif when == 2 then join(get, 1, cx, 1); grow()
    elseif when == 3 then join(get, 1, k == n // 2 and cx or cz, 1); grow()
    elseif when == 4 then grow(); x = x + 1000; z = z + 1 elseif when == 5 then collectgarbage() grow() end
  end
  if how then grow(); join(get, 1, cx, 1); grow() end
  for o = 1, 2 do
    for i = 1, n do
      x = x + 1.0
      s = s + t[i]
      s = s + get(0.5)
    end
    grow()
  end
  return s, x, z, get(0)
end
-- a direct child of the loop (static slot, t2_upvat_c), re-joined and moved
local function child(n, when)
  local c, x, s = 10.0, 0.0, 0.0
  local g = function(y) return c + y end
  local cx, cc = function() return x end, function() return c end
  local t = mk(n)
  hook = function(k)
    if when == 1 then grow(); join(g, 1, cx, 1) elseif when == 2 then join(g, 1, cx, 1); grow()
    elseif when == 3 then join(g, 1, k == n // 2 and cx or cc, 1); grow()
    elseif when == 4 then grow(); c = c + 1000 elseif when == 5 then grow(); x = x + 7; join(cc, 1, cx, 1) join(g, 1, cc, 1) end
  end
  for o = 1, 2 do
    for i = 1, n do
      x = x + 2.0
      s = s + t[i]
      s = s + g(1.5)
    end
    grow()
  end
  return s, x, c
end
return alias, child
]==]

for k = 1, 2 do for w = 0, 5 do for h = 0, 1 do for warm = 0, 2 do
  local f = select(k, load(src)())
  if warm > 0 then f(12, 0) end
  if warm > 1 then f(12, 0) end
  for r = 1, 2 do print("m", k, w, h, warm, f(40, w, h == 1)) end
  f = select(k, load(src)())
  f(9, 0)
  local co = coroutine.wrap(f); print("co", k, w, h, co(40, w, h == 1))
end end end end
