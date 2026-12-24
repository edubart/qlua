-- tier 2: three loops that must have a region with their calls in it: a
-- callee inlined through an upvalue and through a local slot, a builtin
-- through an upvalue.  Behaviour is the same with or without tier 2; the
-- DECISIONS are pinned by the 'decide:' lines below (decide.sh: under
-- LUA_JIT_THRESHOLD=0 LUA_JIT_STATS=1 the tier-2 statistics line must
-- contain each of them; 10 = the loops, two small functions, and what the
-- harness calls through pcall).
-- Every value is printed.
-- decide: inlined: compiled 4,
-- decide: compiled 16, 
collectgarbage()  -- (when the collector runs changes how much is compiled)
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
