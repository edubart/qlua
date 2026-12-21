-- return protocol: every return into a compiled caller enters the CALL's
-- POST companion with base = R[A] + 1 (the returning frame's func + 1),
-- and POST derives the caller's base from it; C functions poll the trap
-- in luaJ_h_callslow.  Covers results landing in many registers, callee
-- frames that grow (move) the stack, C functions that grow it, tail
-- calls of C and Lua functions, vararg callees (frame moved by
-- VARARGPREP), __close on return, errors and coroutines across calls,
-- and a line hook set and cleared by C calls in straight-line code (no
-- back-edge in between: only the poll after the C call sees it); run by
-- diff.sh and stockdiff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local function id(x) return x end
local function two(x) return x, x + 1 end
local function none() end

case("retbase.registers", function(it)
  local a = id(it)
  local b, c = 10, id(it + 1)
  local d, e, f, g = 1, 2, 3, id(a + c)
  local p, q = two(g)
  local r1, r2, r3 = two(q)          -- third result is nil
  local n = none()
  return a, b, c, d, e, f, g, p, q, r1, r2, r3, n
end)

-- callee recursion deep enough to reallocate the stack while the caller
-- waits; the caller then reads its own locals through the new base
case("retbase.stackgrow", function(it)
  local function deep(n, ...)
    local t1, t2, t3, t4, t5, t6, t7, t8 = n, n, n, n, n, n, n, n
    if n == 0 then return select('#', ...) end
    return deep(n - 1, t1, t2, t3, t4, t5, t6, t7, t8) + 0
  end
  local x, y = it * 2, it * 3
  local r = deep(200 + it % 7)
  local z = id(x + y)
  return r, x, y, z
end)

-- C functions that grow the stack, results in non-zero registers
case("retbase.cgrow", function(it)
  local big = {}
  for i = 1, 3000 + it do big[i] = i end
  local a, b = it, select('#', table.unpack(big))
  local c = math.max(table.unpack(big, 1, 2000))
  local s = string.rep("x", 3, ",")
  return a, b, c, s
end)

-- tail calls: of a C function (luaJ_h_tailslow returns to our caller),
-- of a Lua function, of a vararg function
case("retbase.tail", function(it)
  local function tc(a, b) return math.max(a, b) end
  local function tl(a) return id(a * 2) end
  local function va(...) return select('#', ...), ... end
  local function tv(a, b) return va(a, b, a + b) end
  local u, v = 7, tc(it, 5)
  local w = tl(it)
  local n, x, y, z = tv(it, 1)
  return u, v, w, n, x, y, z
end)

-- vararg callees: hidden varargs (frame moved), vararg table, OP_RETURN
-- with C > 0 restoring func before the caller resumes
case("retbase.vararg", function(it)
  local function h(a, ...) local n = select('#', ...) return a, n, ... end
  local function vt(...) local t = {...} return #t, t[1] end
  local k = 3
  local a, n, e1, e2 = h(it, k, k + 1)
  local m, f = vt(it, 2, 3)
  local g = h(k)
  return k, a, n, e1, e2, m, f, g
end)

-- __close on return (OP_RETURN with k), results still in place
case("retbase.close", function(it)
  local log = {}
  local function mk(name) return setmetatable({}, {__close = function() log[#log+1] = name end}) end
  local function f(x)
    local c <close> = mk("c" .. x)
    return x + 1, x + 2
  end
  local q = 5
  local a, b = f(it)
  local c = f(a)
  return q, a, b, c, table.concat(log, ",")
end)

-- errors through compiled calls; caller state after pcall
case("retbase.errors", function(it)
  local function bad(x) if x % 2 == 0 then error("e" .. x) end return x end
  local function mid(x) local y = bad(x) return y + 1 end
  local s = 100
  local ok1, r1 = pcall(mid, it)
  local ok2, r2 = pcall(mid, it + 1)
  return s, ok1, r1, ok2, r2
end)

-- coroutines: yields from inside compiled calls, resumes return into
-- compiled callers
case("retbase.coro", function(it)
  local function inner(x) local y = coroutine.yield(x) return y * 2 end
  local function outer(x) local a = 1 local b = inner(x + a) return a, b end
  local co = coroutine.wrap(outer)
  local k = 9
  local first = co(it)
  local p, q = co(first + 1)
  return k, first, p, q
end)

-- line hook set by a C call (debug.sethook) and cleared by another, with
-- only straight-line code and Lua calls between them: the lines in
-- between are seen only if the return from the first C call polls
local function hooked(n)
  local out = {}
  local a = n
  debug.sethook(function(ev, line) out[#out + 1] = line end, "l")
  a = a + 1
  a = id(a) + 2
  a = a * 3
  debug.sethook()
  return a, #out
end
for rep = 1, 70 do
  local a, n = hooked(rep)
  if rep == 1 or rep == 70 then print("retbase.hook", a, n) end
end

-- the same with the hook set by a metamethod (__index, called from a
-- table helper; __add, from an arithmetic stencil): the trap polls after
-- them must see it now that C calls poll in luaJ_h_callslow and POST no
-- longer does (the poll after __add is mutation point t1.trap.poll)
local hout
local function sethk()
  debug.sethook(function(ev, line) hout[#hout + 1] = line end, "l")
  return 1
end
local hmt = {__index = function(t, k) return sethk() end,
             __add = function(x, y) return sethk() + y end}
local function hooked2(n)
  hout = {}
  local t = setmetatable({}, hmt)
  local a = n % 2 == 0 and t.x or t + 1
  a = a + n
  a = a * 2
  debug.sethook()
  return a, #hout
end
for rep = 1, 70 do
  local a, n = hooked2(rep)
  if rep == 1 or rep == 70 then print("retbase.hook2", a, n) end
end
