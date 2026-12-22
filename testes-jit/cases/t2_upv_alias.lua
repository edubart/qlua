-- tier 2: upvalues that alias the running frame.  Lua's nesting would keep
-- every upvalue a region reads out of the loop's own frame (a closure's
-- upvalues point into its parent's frames), but debug.upvaluejoin can
-- re-target an open upvalue at any live local, including a local of the
-- loop that the region keeps in a register (its stack slot stale).  The
-- region checks it at run time: the loop closure's own upvalues at the
-- first read (points t2.upv.ok, t2.upv.frameget), an inlined callee's at
-- each (point t2.upv.cframe).  Shapes: the loop's own upvalue read as a value, as
-- an inlined callee (hoisted Proto guard), as a builtin (hoisted
-- identity guard); an inlined callee's upvalue, not nested in the loop
-- or a direct child re-joined to another local.  Every value is printed.
local dbg = debug

local function upidx(f, name)
  for k = 1, 255 do
    local n = dbg.getupvalue(f, k)
    if n == nil then return nil end
    if n == name then return k end
  end
end

-- (1) the loop's own upvalue U joined to its local x (no inlining)
local U = 100
local selfjoin
selfjoin = function(n, joinit)
  local s = U - U
  local x = 0
  local function cap() return x end
  if joinit then dbg.upvaluejoin(selfjoin, upidx(selfjoin, "U"), cap, 1) end
  for i = 1, n do
    x = x + i
    s = s + U
  end
  return s, x
end
for r = 1, 5 do print("selfjoin", r, selfjoin(50, r == 3)) end

-- (2) the same, joined before the first call (the region compiles with
-- the alias in place)
local V = 0
local valjoin
valjoin = function(n)
  local x = 0
  local h = function() return x end
  dbg.upvaluejoin(valjoin, upidx(valjoin, "V"), h, 1)
  local s = 0
  for i = 1, n do
    x = x + 1
    s = s + V
  end
  return s, x
end
print("valjoin", valjoin(200))
print("valjoin", valjoin(7))

-- (3) an inlined callee, not nested in the loop, whose upvalue is joined
-- to the loop's local x
local X0 = 100
local function fx() return X0 end
local function notnested(n)
  local x = 0
  local function cap() return x end
  dbg.upvaluejoin(fx, 1, cap, 1)
  local s = 0
  for i = 1, n do
    x = x + i
    s = s + fx()
  end
  return s, x
end
for r = 1, 5 do print("notnested", r, notnested(50)) end

-- (4) the same with an argument; the callee is a top-level function
local A = 0
local function get(y) return A + y end
local function inlbody(n)
  local x = 0
  local h = function() return x end
  dbg.upvaluejoin(get, 1, h, 1)
  local s = 0
  for i = 1, n do
    x = x + 1
    s = s + get(i)
  end
  return s, x
end
print("inlbody", inlbody(200))

-- (5) a direct child of the loop whose upvalue (statically: the loop's
-- local 'c', never written) is re-joined to the written local x
local function child(n)
  local c, x = 1000, 0
  local get2 = function(y) return c + y end
  local h = function() return x end
  dbg.upvaluejoin(get2, 1, h, 1)
  local s = 0
  for i = 1, n do
    x = x + 3
    s = s + get2(i)
  end
  return s, x, c
end
for r = 1, 3 do print("child", r, child(100)) end

-- (6) the loop's upvalue G is the callee (hoisted Proto guard); joined to
-- a local h that the loop reassigns between two Protos
local function f1(a) return a + 1 end
local function f2(a) return a * 100 end
local G = f1
local calleejoin
calleejoin = function(n, joinit)
  local s = G and 0
  local h = f1
  local function cap() return h end
  if joinit then dbg.upvaluejoin(calleejoin, upidx(calleejoin, "G"), cap, 1) end
  local k = f1
  local j = f2
  for i = 1, n do
    s = s + G(i)
    if i % 2 == 0 then h = k else h = j end
  end
  return s
end
for r = 1, 4 do print("calleejoin", r, calleejoin(20, r == 2)) end

-- (7) the same through a swap of two locals (plain MOVEs)
local function add1(x) return x + 1 end
local function add100(x) return x + 100 end
local F = add1
local swapjoin
swapjoin = function(n)
  local cur, alt = add1, add100
  local h = function() return cur end
  dbg.upvaluejoin(swapjoin, upidx(swapjoin, "F"), h, 1)
  local s = 0
  for i = 1, n do
    s = s + F(i)
    cur, alt = alt, cur
  end
  return s
end
print("swapjoin", swapjoin(200))
print("swapjoin", swapjoin(7))

-- (8) a builtin through the loop's upvalue B (hoisted identity guard)
local B = math.floor
local bijoin
bijoin = function(n)
  local cur, alt = math.floor, math.sqrt
  local h = function() return cur end
  dbg.upvaluejoin(bijoin, upidx(bijoin, "B"), h, 1)
  local s = 0
  for i = 1, n do
    s = s + B(i + 0.5)
    cur, alt = alt, cur
  end
  return s
end
for r = 1, 3 do print("bijoin", r, bijoin(200), bijoin(7)) end

-- (9) the loop's upvalue U joined to parameter slot 0 (the lowest slot
-- of the frame: the guard's lower bound), which the loop writes
local UP = 5
local pa
pa = function(x, n, joinit)
  local function cap() return x end
  if joinit then dbg.upvaluejoin(pa, upidx(pa, "UP"), cap, 1) end
  local s = 0
  for i = 1, n do
    x = x + 1
    s = s + UP
  end
  return s, x
end
for r = 1, 6 do print("pa", r, pa(0, 60, r == 4)) end

-- (10) an inlined callee sharing its upvalue with a closure re-joined to
-- a written local (g1 and g3 share c's UpVal, which g3's join re-targets
-- only for g3), and a transitive join (g1 to g2, which points at acc)
local function shared(n, trans)
  local acc, c = 0, 100
  local g1 = function(y) return c + y end
  local g2 = function() return acc end
  local g3 = function() return c end
  if trans then dbg.upvaluejoin(g1, 1, g2, 1)
  else dbg.upvaluejoin(g1, 1, g3, 1); dbg.upvaluejoin(g3, 1, g2, 1) end
  local s = 0
  for i = 1, n do
    acc = acc + 2
    s = s + g1(i)
  end
  return s, acc, g3()
end
for r = 1, 3 do print("shared", r, shared(80, false), shared(80, true)) end

-- (11) coroutines: the frame bounds are the running thread's.  (a) The
-- 'child' shape (5) and a legitimate direct child inside a coroutine;
-- (b) an inlined callee whose upvalue is open on another (suspended)
-- coroutine's stack, then changed there; (c) a loop inside a coroutine
-- whose callee's upvalue is a local of the resuming thread's frame
local function cochild(n, joinit)
  local c, x = 1000, 0
  local get2 = function(y) return c + y end
  local h = function() return x end
  if joinit then dbg.upvaluejoin(get2, 1, h, 1) end
  local s = 0
  for i = 1, n do
    x = x + 3
    s = s + get2(i)
  end
  coroutine.yield(s)
  return s, x, c
end
for r = 1, 4 do
  local co = coroutine.wrap(cochild)
  print("cochild", r, co(100, r % 2 == 0), co())
end
local holder = coroutine.wrap(function()
  local v = 7
  local g = function(y) return v + y end
  coroutine.yield(g)
  v = 9.5
  coroutine.yield(g)
  v = 11
  coroutine.yield(g)
end)
local function useg(g, n)
  local s = 0
  for i = 1, n do s = s + g(i) end
  return s
end
for r = 1, 3 do local g = holder(); print("coheld", r, useg(g, 60), useg(g, 61)) end
local function outer(n)
  local x = 0
  local k = function(y) return x + y end
  local co = coroutine.wrap(function()
    local s = 0
    for i = 1, n do s = s + k(i) end
    coroutine.yield(s)
    for i = 1, n do s = s + k(i) end
    return s
  end)
  local a = co()
  x = 1000
  return a, co(), x
end
for r = 1, 3 do print("cothread", r, outer(50)) end

-- (12) an inlined callee's upvalue joined to slot 0 of the loop's frame
-- (the lower bound of its check, point t2.upv.base), which the loop keeps in
-- a register
local Z0 = 1
local function getz(y) return Z0 + y end
local function slot0(x, n)
  local function cap() return x end
  dbg.upvaluejoin(getz, 1, cap, 1)
  local s = 0
  for i = 1, n do
    x = x + 3
    s = s + getz(i)
  end
  return s, x
end
for r = 1, 3 do print("slot0", r, slot0(0, 60)) end

-- (13) the loop's own upvalue, joined to its local x, written: x must have
-- the value when the loop reads it (point t2.upv.frameset)
local W = 0
local wjoin
wjoin = function(n, joinit, k)
  local x, s = k, k - k
  local function cap() return x end
  if joinit then dbg.upvaluejoin(wjoin, upidx(wjoin, "W"), cap, 1) end
  for i = 1, n do
    W = s + k
    s = s + x
    x = x + k
  end
  return s, x
end
for r = 1, 5 do print("wjoin", r, wjoin(30, r == 3, r % 2 == 0 and 1 or 0.5)) end
