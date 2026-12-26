-- testes-jit/asynchook.lua: run by the host testes-jit/asynchook.c (see
-- there) under each LUA_JIT mode; check.sh compares the outputs.
--
-- Part 1: a hook set by an allocation in the middle of compiled code.
-- '{...}' with 37 values resizes the new table's array in SETLIST (37
-- values and tags plus the length hint: 37 * 9 + 4 bytes), which
-- does not poll the trap afterwards; the instruction after it must
-- still see the hook as the interpreter does.  Each scenario runs HOT
-- times (any threshold compiles it); one line per scenario with the
-- first and the last run.
--
-- Part 2: SIGALRM (lua.c's SIGINT handler) must stop every kind of
-- endless loop: tier-1 back-edges (JMP, FORLOOP, TFORLOOP) and tier-2
-- regions (while and numeric for).

local HOT = 80
local ARM = 37 * 9 + 4
local ARGS = {}
for i = 1, 37 do ARGS[i] = i end

local log, stopnow, lines = {}, false, false
function onhook (ev, ld)
  log[#log + 1] = ev .. "@" .. ld ..
                  (lines and ":" .. debug.getinfo(2, "l").currentline or "")
  if stopnow then debug.sethook(); error("stop", 0) end
end

cnt = 0

-- run 'f(ARGS)' with the hook armed; the log, results and errors
-- ('nogc': no GC step while 'f' runs, whose timing would depend on the
-- mode: compiled code allocates its own data; 'size': of the allocation
-- that sets the hook, default ARM)
local function once (f, mask, count, stop, withlines, nogc, size)
  log, stopnow, lines, cnt = {}, stop, withlines, 0
  local f0 = fired()
  if nogc then collectgarbage("stop"); collectgarbage("step") end
  arm(size or ARM, mask, count)
  local r = table.pack(pcall(f, table.unpack(ARGS)))
  debug.sethook()
  if nogc then collectgarbage("restart") end
  for i = 1, r.n do r[i] = tostring(r[i]) end
  local s = table.concat(r, " ", 1, r.n) .. " cnt=" .. cnt ..
            " fired=" .. (fired() - f0) .. " log=" .. table.concat(log, ",")
  return s
end

-- the function 'f (...)' as a chunk, its upvalues being globals: tier 2 takes
-- functions as a whole, but no chunks, and a hook set in the middle of a
-- region is only seen where that ends (or at a back-edge)
local function chunk (f)
  local info = debug.getinfo(f, "S")
  if info.what == "main" then return f end
  local src, n = {}, 0
  for l in io.lines(info.source:sub(2)) do
    n = n + 1
    if n >= info.linedefined and n <= info.lastlinedefined then src[#src + 1] = l end
  end
  for i = 1, math.huge do
    local name, v = debug.getupvalue(f, i)
    if not name then break end
    if name ~= "_ENV" then _G[name] = v end
  end
  return assert(load(table.concat(src, "\n")
    :match("function [%w ]*%(%.%.%.%)(.*)%f[%w]end%f[%W]"), "=chunk"))
end

local function scenario (name, f, mask, count, stop, withlines, nogc, size)
  local first, last
  f = chunk(f)
  for it = 1, HOT do
    local s = once(f, mask, count, stop, withlines, nogc, size)
    if it == 1 then first = s end
    last = s
  end
  print(name, first, (last ~= first) and ("[hot] " .. last) or "")
end


-- callees, warmed up without hooks so that they are compiled; 'many'
-- returns the 37 values without a poll in its caller (non-vararg
-- functions return through RETURN0/RETURN1, vararg ones through RETURN)
local function callee (x) return x end
local function many () return table.unpack(ARGS) end
local function ret1 () return {many()} end
local function ret0 () local t = {many()} end
for i = 1, 2 * HOT do callee(i); ret1(); ret0() end
local sqrt, abs = math.sqrt, math.abs
local byte = string.byte

-- an append that grows the array from 37 to 64 items ('appendarray',
-- ljit_r_table.c) polls the trap, as the interpreter does after
-- 'luaV_finishset': the hook sees the next instruction
scenario("append", function (...)
  local t, n = {...}, 38
  t[n] = 1
  cnt = cnt + 1
  cnt = cnt + 1
  return #t
end, "", 1, true, false, false, 64 * 9 + 4)
scenario("append-k", function (...)
  local t = {...}
  t[38] = 1
  cnt = cnt + 1
  cnt = cnt + 1
  return #t
end, "", 1, true, false, false, 64 * 9 + 4)

-- FORLOOP back-edge poll: the count hook stops the loop before the
-- second 'cnt = cnt + 1'
scenario("forloop", function (...)
  for i = 1, 100 do
    cnt = cnt + 1
    local t = {...}
  end
end, "", 1, true)

-- JMP back-edge poll
scenario("while", function (...)
  while true do
    cnt = cnt + 1
    local t = {...}
  end
end, "", 1, true)

-- TFORLOOP back-edge poll
scenario("tfor", function (...)
  for _ in next, {1, 2, 3, 4, 5} do
    cnt = cnt + 1
    local t = {...}
  end
end, "", 1, true)

-- the callee's prologue: the call hook must run for 'callee' (nothing
-- between the SETLIST and the CALL polls the trap)
scenario("call", function (...)
  local t = {...}
  local r = callee(37)
  return r
end, "c", 0, false)

-- the same through a tail call
scenario("tailcall", function (...)
  local t = {...}
  return callee(37)
end, "c", 0, false)

-- RETURN1, RETURN0 and RETURN: the return hook must run
scenario("return1", function (...)
  local t = ret1()
  return #t
end, "r", 0, false)
scenario("return0", function (...)
  ret0()
  return cnt
end, "r", 0, false)
scenario("return", function (...)
  local function inner (...) local t = {...}; return #t, t[1] end
  local a, b = inner(...)
  return a + b
end, "r", 0, false)
scenario("return2", function (...)
  local function inner (x) local t = {x}; return #t, t[1] end
  local a, b = inner(...)
  return a + b
end, "r", 0, false)

-- CALL intrinsics: with hooks the C function must be called (call hook)
scenario("sqrt", function (...)
  local t = {...}
  local y = sqrt(37)
  return y
end, "c", 0, false)
scenario("abs", function (...)
  local t = {...}
  local y = abs(-37)
  return y
end, "c", 0, false)
-- the same under a name that is no builtin's (the real call)
local q = math.sqrt
scenario("sqrt-alias", function (...)
  local t = {...}
  local y = q(37)
  return y
end, "c", 0, false)
scenario("byte", function (...)
  local t = {...}
  local y = byte("abc", 2)
  return y
end, "c", 0, false)
-- the library intrinsics of ljit_r_lib.c (INTR_GUARD's hook test)
scenario("char", function (...)
  local t = {...}
  local y = string.char(65)
  return y
end, "c", 0, false)
scenario("type", function (...)
  local t = {...}
  local y = type(t)
  return y
end, "c", 0, false)
scenario("select", function (...)
  local t = {...}
  local y = select(2, 7, 8, 9)
  return y
end, "c", 0, false)

-- library functions called without a C frame (ljit_r_lib.c), as a call
-- and as a tail call
scenario("lib", function (...)
  local t = {...}
  local y = math.min(3, 2, 1)
  return y
end, "c", 0, false)
scenario("lib-tail", function (...)
  local t = {...}
  return math.min(3, 2, 1)
end, "c", 0, false)

-- coroutine.yield without a 'longjmp' (ljit_r_call.c)
-- (a coroutine arms its own hook; no pcall: below one, yield jumps)
do
  local function f (...)
    arm(ARM, "c", 0)
    local t = {...}
    local y = coroutine.yield(5)
    return y
  end
  local first, last
  log, stopnow, lines = {}, false, false
  for it = 1, HOT do
    local co = coroutine.create(f)
    log = {}
    local _, a = coroutine.resume(co, table.unpack(ARGS))
    debug.sethook(co)
    local _, b = coroutine.resume(co, 6)
    last = a .. " " .. b .. " log=" .. table.concat(log, ",")
    first = first or last
  end
  print("yield", first, last)
end

-- TFORCALL over the iterator of 'ipairs' (computed inline without
-- hooks): with hooks the C function must be called (call hook)
local ipaux = ipairs({})
scenario("ipairs", function (...)
  local t = {...}
  local s = 0
  for i, v in ipaux, t, 35 do s = s + v end
  return s
end, "c", 0, false)

-- a loop region with a builtin call (t2bi), compiled without hooks: with
-- the hook set before the loop, every math.floor call is a real call the
-- hook sees (the region is entered with hooks off only; a hook installed
-- asynchronously while it runs is seen at its back-edge poll, as if the
-- signal had come then)
local floor = math.floor
local function bloop (...)
  local t = {...}
  local x = 0
  for i = 1, 20 do x = x + floor(i * 0.5) end
  return x, #t
end
bloop = chunk(bloop)
for i = 1, 2 * HOT do bloop(1, 2) end
scenario("t2-builtin-call", bloop, "c", 0, false)
-- a count hook set by the SETLIST of a vararg function before a for
-- loop (each event logs its line): the interpreter does not see it before
-- its next 'updatetrap' (the C call, the FORLOOP), so the instructions
-- before it are not counted; neither may compiled code count them, also
-- under LUA_JIT_STRESS=exit (whose exit stubs go on in compiled code when
-- a hook is on, as the code without stress does)
local function cloop (...)
  local t = {...}
  local x = 0
  for i = 1, 20 do x = x + floor(i * 0.5) end
  return x, #t
end
local function dloop (...)
  local t = {...}
  local x = 0
  for i = 1, 20 do x = x + i // 1 end
  return x, #t
end
cloop, dloop = chunk(cloop), chunk(dloop)
for i = 1, 2 * HOT do cloop(1, 2); dloop(1, 2) end
scenario("count-loop-call", cloop, "", 7, false, true)
scenario("count-loop-idiv", dloop, "", 7, false, true)

-- Where the interpreter notices the hook: its 'trap' is refreshed only
-- at 'updatetrap' points (after a Protect-ed call, a taken jump, a GC
-- step in checkGC, ...).  Compiled code must not notice it anywhere
-- else: each shape below has the instruction under test right after the
-- arming SETLIST, then a short loop; count hooks of several periods and
-- a line hook (each event logs its line) must give the interpreter's
-- sequence.
--  ret0/ret1/retv: RETURN0/RETURN1/RETURN do luaD_poscall with the hook
--    and do not trace the RETURN itself;
--  clos/ntab: CLOSURE/NEWTABLE refresh the trap only when a GC step ran;
--  tfor*: TFORCALL refreshes it, then runs TFORLOOP without tracing it;
--  bkey/setex: a table access done by the generic path whose fast path
--    hits (no luaV_finishget/finishset) does not refresh it;
--  vaall/vafix: VARARG ('Protect') refreshes it.
local function r0 () local t = {many()} end
local function r1 () return {many()} end
local function rv (...) local t = {...}; return t, 1 end
local function itl (s, c) if c < 3 then return c + 1 end end
local BK = {[true] = 5}
local function va (...) local t = {many()}; return ... end
local SH = {
  {"ret0", function (...) r0(); local x = 0
     for i = 1, 5 do x = x + i end; return x end},
  {"ret1", function (...) local t = r1(); local x = #t
     for i = 1, 5 do x = x + i end; return x end},
  {"retv", function (...) local t, a = rv(...); local x = a
     for i = 1, 5 do x = x + i end; return x end},
  {"clos", function (...) local t = {...}; local g = function () return 1 end
     local x = 0; for i = 1, 5 do x = x + i end; return x end},
  {"ntab", function (...) local t = {...}; local u = {}; local v = {1, 2}
     local w = {a = 1}; local x = 0; for i = 1, 5 do x = x + i end; return x end},
  {"ntbig", load("local t = {...}; local u = {" .. ("1,"):rep(70) .. [[}
     local x = 0; for i = 1, 5 do x = x + i end; return x]])},  -- (no template)
  {"tfor", function (...) local t = {...}; local x = 0
     for k, v in next, {1, 2} do x = x + v end; return x end},
  {"tforlua", function (...) local t = {...}; local x = 0
     for c in itl, nil, 0 do x = x + c end; return x end},
  {"bkey", function (...) local t = {...}; local k = true; local v = BK[k]
     BK[k] = v; local x = v + 1; for i = 1, 5 do x = x + i end; return x end},
  {"vaall", function (...) local a, b = va(3, 4, 5); local x = a + b
     for i = 1, 5 do x = x + i end; return x end},
  {"vafix", function (...) local t = {...}; local a, b = ...; local x = a + b
     for i = 1, 5 do x = x + i end; return x end},
}
for _, sh in ipairs(SH) do
  sh[2] = chunk(sh[2])
  for i = 1, 2 * HOT do sh[2](1, 2) end
  for _, c in ipairs{1, 2, 3, 7} do
    scenario(sh[1] .. "-count" .. c, sh[2], "", c, false, true, true)
  end
  scenario(sh[1] .. "-line", sh[2], "l", 0, false, true, true)
  scenario(sh[1] .. "-cr", sh[2], "cr", 0, false, false, true)
end

-- a loop region with an inlined Lua callee, compiled without
-- hooks.  An inlined body allocates nothing and calls nothing, so no
-- 'arm' can fire inside it: the hook is set by the SETLIST before the
-- loop, and stock observes every 'inl' call as a real call (call and
-- return events, its line and its counted instructions); the region is
-- entered with hooks off only, so tier 1 makes the real calls.  The
-- asynchronous case proper (a signal while the inlined body runs) is
-- 't2-inline' in part 2.
local function inl (x, y) local z = x * 2; return z + y end
local function iloop (...)
  local t = {...}
  local x = 0
  for i = 1, 6 do x = x + inl(i, 1) end
  return x, #t
end
iloop = chunk(iloop)
for i = 1, 2 * HOT do iloop(1, 2) end
scenario("t2-inline-call", iloop, "c", 0, false)
scenario("t2-inline-cr", iloop, "cr", 0, false, true)
scenario("t2-inline-line", iloop, "l", 0, false, true)
scenario("t2-inline-count", iloop, "", 3, false, true)

-- Part 1b: a hook armed by a periodic signal (tick) lands, in a compiled
-- loop, at a region's back-edge poll, which exits to the interpreter; the
-- loop has an inlined callee 'ig' (reading the upvalue KF) and a builtin.
-- 't2-inline-frame' (and 't2-builtin-frame', the builtin alone): the hook
-- dumps every slot of the loop's frame with debug.getlocal, '(temporary)'
-- ones included (what the exit wrote back: caller registers, the callee's
-- dead slots, the builtin's push slot).  The named locals must satisfy
-- the loop's invariant, and the whole frame must be one that the
-- interpreter has at some instruction of the same iteration (other runs
-- of the function, under a count hook, so not compiled, look for it).
-- 't2-inline-join': the hook joins the upvalue of the inlined callee 'kz'
-- (no arguments; loop 'fj') to the loop's local x (kept in a register) at
-- a random iteration; the sum must be the closed form for a split at that
-- iteration (the alias guard at the inlined CALL, t2.upv.cframe).
-- The hook removes itself, so the loop runs compiled again.  Each part
-- runs until enough signals hit the loop (WANT; at most 20 s of CPU).
-- Only booleans and counts that do not depend on where the signal lands
-- are printed.
do
  local K = 10
  local floor = math.floor
  local Z = 0
  local KF = 10.0
  -- (floats: its temporaries get registers, so that only 'inlret' puts
  -- them in their slots)
  local function ig (y) return KF + (y * 1.0 + y * 1.0) end
  local function kz () return Z end
  local function zref () return Z end
  local CAP, JI, MODE = nil, nil, "frame"
  local cf   -- the function whose frame is inspected
  local bad, checks, joins = 0, 0, 0
  local WANT, frames = 12, {}
  -- (the call for 'd', outside the loop, makes the frame cover the
  -- slots that the loop's calls leave dead: the inlined callee's in 'f',
  -- the builtin's push in 'fb'; in the loop they would make tier 2
  -- reject it)
  local function f (n)
    local s, x = 0.0, 0
    local d = math.max(0, 0, 0, 0, 0, 0, 0, 0)
    for i = 1, n do
      x = x + 1
      s = s + (floor(i * 0.5) - floor(i * 0.5) + ig(i))
    end
    return s, x
  end
  local function fb (n)
    local s, x = 0, 0
    local d = math.max(0, 0, 0, 0, 0, 0, 0, 0)
    for i = 1, n do
      x = x + 1
      s = s + (K + i * 2) + floor(i * 0.5) * 0
    end
    return s, x
  end
  local function fj (n)
    local s, x = 0, 0
    local cap = function () return x end
    CAP = cap
    for i = 1, n do
      x = x + i
      s = s + kz()
    end
    CAP = nil
    return s, x
  end
  local function sumto (q) return K * q + q * (q + 1) end
  -- every slot of the frame at level 'lv' of the caller but the last
  -- 'skip' ones, in one string (compared within this process only: it
  -- has addresses), and local i
  local function dump (lv, skip)
    local out, i, k = {}, nil, 1
    while true do
      local name, v = debug.getlocal(lv + 1, k)
      if not name then return table.concat(out, " ", 1, #out - skip), i end
      if name == "i" then i = v end
      out[k] = name .. "=" .. (name == "(temporary)" and "?" or  -- (may be older)
                               (math.type(v) or "") .. tostring(v))
      k = k + 1
    end
  end
  -- level of the running 'f' (level 'lv' of the caller, or below it)
  local function levelof (f, lv)
    while true do
      local info = debug.getinfo(lv + 1, "f")
      if not info then return nil end
      if info.func == f then return lv end
      lv = lv + 1
    end
  end
  -- the frame of 'f(n)' in the interpreter before its N-th instruction:
  -- one hook event per run, as in the runs that a signal stops (what a
  -- hook pushes above a callee's frame lands in dead slots of 'f').
  -- (Right above the frame that a hook interrupts, ldblib.c's 'hookf'
  -- pushes its hook table, which the host's hook does not.)
  local function frameat (f, n, N)
    local d, i
    debug.sethook(function ()
      debug.sethook()
      local lv = levelof(f, 2)
      if lv then d, i = dump(lv, lv == 2 and 1 or 0) end
    end, "", N)
    f(n)
    debug.sethook()
    return d, i
  end
  local function ninstr (f, n)  -- instructions of a run
    local c = 0
    debug.sethook(function () c = c + 1 end, "", 1)
    f(n)
    debug.sethook()
    return c
  end
  -- does the interpreter have the frame 'd' of 'f(n)' in iteration 'i'?
  local function isframe (f, n, d, i)
    local n1 = ninstr(f, 1)
    local per = ninstr(f, 2) - n1   -- of one iteration
    for N = (i - 1) * per, i * per + n1 do
      if frameat(f, n, N) == d then return true end
    end
    return false
  end
  local function seesi (lv)
    for k = 1, 20 do
      local name = debug.getlocal(lv + 1, k)
      if name == "i" or name == nil then return name end
    end
  end
  function onhook ()
    local lv = levelof(MODE == "join" and fj or cf, 2)
    -- (a region stops at the end of a turn, where 'i' is no local: go on to the next)
    if lv and not seesi(lv) then return end
    debug.sethook()
    if not lv then return end
    if MODE == "join" then
      if JI or not CAP then return end
      local i
      for k = 1, 20 do
        local name, v = debug.getlocal(lv, k)
        if name == "i" then i = v end
        if name == nil then break end
      end
      if i then debug.upvaluejoin(kz, 1, CAP, 1); JI = i end
      return
    end
    local vals, k = {}, 1
    while true do
      local name, v = debug.getlocal(lv, k)
      if not name then break end
      if name:sub(1, 1) ~= "(" then vals[name] = v end
      k = k + 1
    end
    -- (from the third iteration on every temporary was written by the loop)
    if vals.i and vals.i >= 3 and #frames < WANT then
      local d, i = dump(lv, 0)
      frames[#frames + 1] = {d, i}
    end
    local s, x, i = vals.s, vals.x, vals.i
    if s and x and i then
      checks = checks + 1
      local ok = false
      for q = i - 1, i do
        if (x == q or x == q + 1) and
           (s == sumto(q) or s == sumto(q - 1)) then ok = true end
      end
      if not ok then bad = bad + 1; if bad < 5 then print("BAD", i, x, s) end end
    end
  end
  for r = 1, HOT do f(100); fb(100); fj(100) end   -- compiled without hooks
  local n = 2000
  local t0
  for _, c in ipairs{{"t2-inline-frame", f}, {"t2-builtin-frame", fb}} do
    cf, frames, bad, checks, t0 = c[2], {}, 0, 0, os.clock()
    tick(200, "", 1)
    while #frames < WANT and os.clock() - t0 < 20 do cf(n) end
    tick(0)
    debug.sethook()
    for _, fr in ipairs(frames) do
      if not isframe(cf, n, fr[1], fr[2]) then
        bad = bad + 1
        if bad < 5 then print("BADFRAME", fr[1]) end
      end
    end
    print(c[1], "checks", checks >= WANT, "frames", #frames, "bad", bad)
  end
  MODE, bad = "join", 0
  t0 = os.clock()
  tick(200, "crl", 1)
  while joins < WANT and os.clock() - t0 < 20 do
    JI = nil
    local s = fj(n)
    if JI then
      joins = joins + 1
      local ok = false
      for j = JI - 1, JI + 1 do  -- from iteration j on, kz() reads x
        local e = 0
        for i = 1, n do e = e + (i < j and 0 or i * (i + 1) // 2) end
        if e == s then ok = true end
      end
      if not ok then bad = bad + 1; if bad < 5 then print("BADJ", r, JI, s) end end
      debug.upvaluejoin(kz, 1, zref, 1)
    elseif s ~= 0 then bad = bad + 1; print("BADN", r, s) end
  end
  tick(0)
  debug.sethook()
  print("t2-inline-join", "joins", joins, "bad", bad)
end

-- Part 2: endless loops stopped by SIGALRM
local function stopped (name, f)
  alarm(20)
  local ok, msg = pcall(f)
  -- (where the signal lands decides the position prefix of the message)
  print(name, ok, (tostring(msg):match("interrupted!$")))
end

stopped("t2-while", function ()
  local x = 0
  while true do x = x + 1 end
end)
stopped("t2-for", function ()
  local x = 0.0
  for i = 1, math.maxinteger do x = x + i end
end)
-- more integers than registers: the count of the loop stays in its slot
stopped("t2-for-slots", function ()
  local a, b, c, d, e, f = 1, 2, 3, 4, 5, 6
  for i = 1, math.maxinteger do
    a = a + b; b = b ~ c; c = c + d; d = d ~ e; e = e + f; f = f ~ a
    a = a ~ e; b = b + f; c = c ~ a; d = d + b; e = e ~ c; f = f + i
  end
end)
-- the region runs the inlined body of 'inl' when the signal sets the
-- hook (call, return, line and count): stock stops in the loop or in
-- the callee, both 'interrupted!'
stopped("t2-inline", function ()
  local x = 0
  while true do x = inl(x, 1) % 1000 end
end)
stopped("t2-builtin", function ()
  local floor, x = math.floor, 0
  while true do x = floor(x * 0.5 + 1.5) end
end)
-- functions with '...', which are regions as a whole: loops, and calls without any
stopped("t2-vararg-while", function (...)
  local x = select("#", ...)
  while true do x = x + 1 end
end)
stopped("t2-vararg-for", function (...)
  local x = 0.0
  for i = 1, math.maxinteger do x = x + i end
end)
do
  local function tail (n, ...) return tail(n + 1, ...) end
  stopped("t2-vararg-tail", function () return tail(1, 2, 3) end)
end
stopped("t1-while", function ()
  local t = {x = 0}
  while true do t.x = t.x + 1 end
end)
stopped("t1-for", function ()
  local t = {x = 0}
  for i = 1, math.maxinteger do t.x = i end
end)
stopped("t1-repeat", function ()
  local t = {x = 0}
  repeat t.x = t.x + 1 until t.x < 0
end)
stopped("t1-tfor", function ()
  local function it () return 1 end
  local t = {x = 0}
  for _ in it do t.x = t.x + 1 end
end)

-- coroutine.yield in compiled code that 'lua_resume' continues after a hook
-- yielded there ('resume', ldo.c), with the hook gone
do
  local yield = coroutine.yield
  local function sum (k)
    local s = 0
    for i = 1, k do
      s = s + (yield(i) or 0)
    end
    return s
  end
  local function calls (k)
    local s = sum(k)
    s = s + yield(k)
    return s
  end
  for n = 1, 12 do
    local y, r, y2, r2
    for _ = 1, 40 do
      y, r = hookyield(n, function () local a = sum(3); return a end)
      y2, r2 = hookyield(n, function () return calls(3) + 1 end)
    end
    print("hookyield", n, y, r, y2, r2)
  end
end

-- a method that compiled code relies on gets another value by the C API
-- ('luaJ_storing', ljit.h; stores by Lua code: cases/t2_class_watch.lua)
for how = 1, 3 do
  local run = load("local o, n = ... local s = 0 for i = 1, n do s = s + o:get() + i % 3 end return s")
  local C = {name = 1, get = function (o) return o.x end}
  C.__index = C
  local o = setmetatable({x = 1}, C)
  for i = 1, 30 do run(o, 200) end
  store(C, "get", function (o) return o.x * 2 end, how)
  print("store", how, run(o, 300))
end

-- many states, each with its own compiled code
print("states", states(150))

-- code that was compiled before the system refuses new code goes on, and new
-- functions run without any
do
  local function new (k)
    return load("local n = ... local function f (x) return x + " .. k ..
                " end local s = 0 for i = 1, n do s = s + f(i) end return s")
  end
  local old = {new(1), new(2)}
  print("sandbox", old[1](500), old[2](1))
  print("sandbox", sandbox(function ()
    for k = 3, 12 do print("sandbox", new(k)(500), old[1](500), old[2](500)) end
  end))
end

-- a yield in a thread without 'lua_resume' (ljit_r_call.c): stock jumps to
-- the handler of the main thread, the 'dofile' that runs this file, which
-- ends without an error: this must stay last
print("callthread")
local function deep (n) if n > 0 then deep(n - 1) end end  -- makes room
local function noresume () deep(20) coroutine.yield(1) print("not reached") end
for i = 1, HOT do coroutine.wrap(noresume)() end
callthread(noresume)
print("not reached either")
