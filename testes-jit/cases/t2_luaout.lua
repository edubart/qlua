-- tier 2: the property LUAOUT ("no Lua code runs inside a region",
-- ljit_r_t2.c).  Regions whose soundness needs it: a pure callee inlined
-- through an upvalue (hoisted Proto guard) and through a local slot the
-- loop never writes (hoisted), a builtin through an upvalue (hoisted
-- identity guard).  Behaviour is the same with or without tier 2; the
-- DECISIONS are pinned by the 'decide:' lines below (decide.sh: under
-- LUA_JIT_THRESHOLD=0 LUA_JIT_STATS=1 the tier-2 statistics line must
-- contain each of them), so a change that turns inlining or hoisting off
-- for these loops (mutation point t2.luaout.fake: the property as if
-- some stencil ran Lua code) is caught.  Every value is printed.
-- decide: inlined: compiled 2,
-- decide: compiled 3, rejected 0 
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local function S(v)
  if type(v) ~= "number" then return type(v) end
  return (tostring(v):gsub("%-nan", "nan")) .. ":" .. math.type(v)
end

local function sq(x, y) return x * x + y end
local FLR = math.floor

case("inline-upvalue", function(it)
  local s = 0
  for i = 1, 40 do s = s + sq(i, it) end
  return S(s)
end)

case("inline-slot", function(it)
  local f = sq
  local s = 0.5
  for i = 1, 40 do s = s + f(i * 0.5, 1) end
  return S(s)
end)

case("builtin-upvalue", function(it)
  local s = 0
  for i = 1, 40 do s = s + FLR(i * 0.75 + it) end
  return S(s)
end)
