-- tier 2 (t2inl): the Proto dependency (T2Dep, ljit_r_t2.c) under
-- collector pressure.  A region dies when a Proto it inlined is freed
-- (luaJ_t2_depsfree); a region's list is unlinked when its own function
-- is freed (freedeps).  Callers and callees are made by 'load' (a new
-- Proto each time, whose address the allocator may give to the next one,
-- which a stale Proto guard would take for the old one) and freed in
-- every order: the callee before its caller, the caller before its
-- callee, both in one cycle, under collectgarbage("step") between calls,
-- in incremental and generational mode; at the end many callers and
-- callees with live regions (one in a suspended coroutine) are left for
-- lua_close.  Run by diff.sh (release, ltests, asan) and stockdiff.sh.
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local function S(v)
  if type(v) ~= "number" then return type(v) end
  return (tostring(v):gsub("%-nan", "nan")) .. ":" .. math.type(v)
end

-- a callee: pure, with an upvalue (k) and a per-Proto constant (m)
local function callee(m, k)
  return load(string.format(
    "local k = ...; return function(x, y) return x * %d + y - k end", m))(k)
end
-- callers: through a parameter (slot, hoisted guard) or an upvalue
local CALLER_P = "return function(f, n) local s = 0 " ..
  "for i = 1, n do s = s + f(i, 3) end return s end"
local CALLER_U = "local f = ...; return function(n) local s = 0.5 " ..
  "for i = 1, n do s = s + f(i, 0.25) end return s end"
local function callerp() return load(CALLER_P)() end
local function calleru(f) return load(CALLER_U)(f) end

local function step(n) for _ = 1, n do collectgarbage("step", 0) end end

for _, mode in ipairs{"incremental", "generational"} do
  collectgarbage(mode)

  -- 1. the callee dies first: one caller, a new callee Proto per call
  local K = callerp()
  case(mode .. " callee-first", function(it)
    local r = K(callee(it % 5 + 1, it), 40)
    step(it % 4)
    return S(r)
  end)

  -- 2. the caller dies first: one callee, a new caller Proto per call
  local C = callee(3, 1)
  case(mode .. " caller-first", function(it)
    local r = callerp()(C, 40)
    step(it % 3)
    return S(r)
  end)

  -- 3. both new every call, through an upvalue; full cycles now and then
  case(mode .. " both", function(it)
    local r = calleru(callee(it % 7 + 1, -it))(40)
    if it % 9 == 0 then collectgarbage() else step(1) end
    return S(r)
  end)

  -- 4. a caller kept, its callee replaced and collected mid-run: the old
  --    region dies; a new callee (maybe at the old address) must not be
  --    taken for the old one
  local K4, f1 = callerp(), callee(2, 0)
  case(mode .. " replace", function(it)
    local s = K4(f1, 40)
    if it % 5 == 0 then f1 = nil; collectgarbage(); f1 = callee(it % 4 + 3, 0) end
    return S(s)
  end)
end

-- 5. live regions left for lua_close (in sweep order): callers and
--    callees alive at exit, and a coroutine suspended between calls of
--    a function whose loop has an inlined call
KEEP = {}
for j = 1, 20 do
  local f = callee(j, j)
  local k = (j % 2 == 0) and callerp() or calleru(f)
  local r = (j % 2 == 0) and k(f, 50) or k(50)
  KEEP[#KEEP + 1] = {f, k}
  print("keep", j, S(r))
end
CO = coroutine.wrap(function()
  local K2, f = callerp(), callee(4, 2)
  while true do coroutine.yield(K2(f, 70)) end
end)
for _ = 1, 3 do print("co", S(CO())) end
step(5)
