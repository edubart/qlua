-- VARARGPREP__hid: the named vararg parameter of a function without a
-- vararg table ('...t' used only as t[i] / t.n) is nil, as in
-- luaT_adjustvarargs; the inline path left stale stack contents in its
-- register (visible to debug.getlocal, marked by the GC)
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local function junk (a, b, c, d, e, f, g, h)
  local x, y, z = {}, "junk", 42
  return x
end
local function f (...t) local n = t.n; return debug.getlocal(1, 1) end
local function g (a, ...t) local n = t[1]; return debug.getlocal(1, 2) end
local function h (a, b, ...t)
  local n = t.n
  collectgarbage("step")
  return n, debug.getlocal(1, 3)
end
case("vahid.param", function (it)
  junk(1, 2, 3, 4, 5, 6, 7, 8)
  local r1 = table.pack(f(1, 2, 3))
  junk(1, 2, 3, 4, 5, 6, 7, 8)
  local r2 = table.pack(g(1, 2, 3))
  junk(1, 2, 3, 4, 5, 6, 7, 8)
  local r3 = table.pack(f())
  junk(1, 2, 3, 4, 5, 6, 7, 8)
  local r4 = table.pack(h(1, 2, 3, 4))
  return r1[1], r1[2], r2[1], r2[2], r3[1], r3[2], r4[1], r4[2], r4[3]
end)
