-- testes-jit/fuzzgen_gc.lua SEED [NSTMTS] > prog.lua
-- Random programs that mix the garbage collector with everything that
-- stores a reference: barriers of tables, metatables and upvalues (open,
-- closed, of the running frame, of suspended and dead coroutines), weak
-- tables and ephemerons, finalizers that change what the running loop uses
-- (metatables, arrays, upvalues, functions the region inlined, the
-- collector's mode), functions made by 'load' and dropped, all inside hot
-- loops with typed code between the collections.
-- Two kinds of programs:
--   odd seeds ("exact"): the collector is stopped and runs only in full
--     collections, so that what is dead, the order of finalizers and the
--     contents of weak tables are printed too;
--   even seeds ("free"): the collector runs all the time, in changing modes
--     and with small pauses; printed is only what does not depend on when.
-- Each object has a check (field 'tag' made from 'id'): V(o) verifies it, so
-- that an object freed too early shows without a sanitizer.
-- In builds with the test library (T) the programs also put the collector
-- into each of its states, make allocations fail once (an emergency
-- collection) and call T.checkmemory, which verifies the
-- invariants of colors and ages, after stores (GCFUZZ_T=0: not).
-- T.checkmemory is not used in generational mode, where that of Lua 5.5.1
-- rejects an open upvalue of age old1 with a new value; with the check in
-- testobjref1 (ltests.c) corrected set GCFUZZ_GENCHK=1.
-- In builds with HARDMEMTESTS (a full collection wherever the collector may
-- run) GCFUZZ_HARD=1 lets the collector run in exact programs too: then
-- finalizers run in the middle of loops at every allocation, always the same.
-- Deterministic per seed.  With stock: fuzz.sh --gen gc --stock --seeds 1..2000.
-- With the test library: fuzz.sh --gen gc --lua .build/ltests/lua --mode thr0
-- (reference: the same binary with LUA_JIT=0).
local seed = tonumber(arg[1]); math.randomseed(seed)
local NST = tonumber(arg[2]) or 40
local R = math.random
local EXACT = seed % 2 == 1
local function pick(t) return t[R(#t)] end
local function F(s, ...) return (s:format(...)) end

print("local EXACT, SEED = " .. tostring(EXACT) .. ", " .. seed)
print([=[
local T = os.getenv("GCFUZZ_T") ~= "0" and rawget(_G, "T") or nil
local setmetatable, getmetatable, cg, unpack = setmetatable, getmetatable, collectgarbage, table.unpack
local out, nout = {}, 0
local function O(x)
  if type(x) == "table" or type(x) == "function" or type(x) == "thread" then x = type(x) end
  local s = tostring(x)  -- (may run a finalizer that comes here too, or fail)
  local n = nout + 1; if n < 4000 then out[n] = s end; nout = n
end
local N = 0              -- objects made
local function mk(i) N = N + 1; return {id = i, tag = "o" .. i, sub = {i}} end
local function mkf(i) return {id = i, tag = "o" .. i, sub = {i}, x = i + 0.5, y = i * 2} end
local function V(o)      -- the id of a valid object, or the value
  if type(o) == "table" then
    local id = rawget(o, "id")
    if id then
      if rawget(o, "tag") ~= "o" .. id or rawget(o, "sub")[1] ~= id then error("CORRUPT object") end
      return id
    end
    return "t"
  end
  return type(o) == "function" and "f" or o
end
local OV = EXACT and O or function() end  -- (what a finalizer may change)
local GEN = os.getenv("GCFUZZ_GENCHK")
local NC = 0
local STATES = {"propagate", "enteratomic", "sweepallgc", "sweepfinobj", "sweeptobefnz", "sweepend", "callfin", "pause"}
local kind = "incremental"; cg(kind)  -- (lua.c starts in generational mode)
local function mode(m) if cg(m) then kind = m end end
local busy = false       -- in a finalizer
local function gcst(n)   -- the collector to its state number n
  if T and not EXACT and not busy and kind == "incremental" then T.gcstate(STATES[n % 8 + 1]) else cg("step", n % 3) end
end
local function chk() NC = NC + 1; if T and not busy and (GEN or kind ~= "generational") and NC % 5 == 0 and NC < 500 then T.checkmemory() end end
-- the next allocation fails once: an emergency collection inside it
local fail = T and T.allocfailnext or function() end
local function count(t) local n = 0; for _ in next, t do n = n + 1 end return n end
local function E(f, ...)
  local ok, m
  if SEED % 3 == 0 then  -- in a new thread: a small stack, which the collector shrinks again
    ok, m = coroutine.wrap(function(...) return pcall(f, ...) end)(...)
  else ok, m = pcall(f, ...) end
  if not ok then
    m = tostring(m)
    if m:find("CORRUPT") then print(m); os.exit(3) end
    if EXACT then O((m:gsub("0x%x+", "PTR"))) end
  end
end
-- shared by the functions and the finalizers
local t1, t2, t3 = mk(1), mkf(2), mk(3)
local arr, fa, objs = {}, {}, {}
local wk, wv, we = setmetatable({}, {__mode = "k"}), setmetatable({}, {__mode = "v"}), setmetatable({}, {__mode = "k"})
local cls = {m = function(o, k) return (rawget(o, "id") or 0) + k end, c = 7}; cls.__index = cls
local u1, u2, u3 = mk(4), 0, 1.5
local fs, cos, RES, log = {}, {}, {}, {}
local leaf = function(x) return x * 2 + 1 end
local leaf2 = function(o) return o.id + 1 end
local getu, setu = function() return u1 end, function(v) u1 = v end
local nfin = 0
local function fin(o)     -- the usual finalizer: is the object whole?
  V(o); nfin = nfin + 1
  if EXACT then O("fin" .. tostring(rawget(o, "id"))) end
end
local function reset()
  t1, t2, t3 = mk(1), mkf(2), mk(3)
  for i = 1, 12 do arr[i] = mkf(i); fa[i] = i + 0.25; objs[i] = setmetatable(mkf(i), cls) end
  for i = 13, #arr do arr[i] = nil end
end
reset()
if EXACT then if not os.getenv("GCFUZZ_HARD") then cg("stop") end else cg("param", "pause", 100 + SEED % 50); cg("param", "stepmul", 50 + SEED % 400) end
]=])

local SV = {"t1", "t2", "t3", "u1", "objs[i % 12 + 1]", "arr[i % 12 + 1]"}
local FLD = {"a", "b", "c", "sub2", "n"}
local OBJ = {"mk(i)", "mkf(i)", "mk(i + 100)", "setmetatable(mk(i), cls)", "setmetatable(mkf(i), {__gc = fin})",
  "{id = i, tag = 'o' .. i, sub = {i}}", "{id = i, tag = 'o' .. i, sub = {(i)}, mk(i), mk(i + 1)}", "t1", "u1"}
local function obj() return pick(OBJ) end
local function strong() return pick(SV) end

-- bodies of finalizers: 'o' is the object
local FINS = {
  "V(o); t1.a = o", "t1 = mk(1)", "u1 = o", "u2 = u2 + 0", "arr[3] = mkf(3)",
  "fa[2] = 2.25", "leaf = function(x) return x * 2 + 1 end", "RES[#RES % 20 + 1] = o",
  "setmetatable(objs[2], {__index = cls})", "objs[3] = setmetatable(mkf(3), cls)",
  "setmetatable(o, getmetatable(o)); if nfin % 3 == 0 then u1 = o end",
  "cg(); cg('step')", "coroutine.wrap(function() local x = o; t2.b = function() return x end; coroutine.yield() end)()",
  "for j = 1, 5 do t3['z' .. j] = mk(j) end; for j = 1, 5 do t3['z' .. j] = nil end",
  "arr[13] = nil; arr[12] = mkf(12)", "local s = 0; for j = 1, 12 do s = s + arr[j].x end; if s ~= 84.0 then error('CORRUPT sum') end",
  "debug.setupvalue(getu, 1, mk(5))", "local f = load('return function(x) return x * 2 + 1 end')(); leaf = f",
  "cls.m = function(o, k) return (rawget(o, 'id') or 0) + k end", "cls.c = 7", "wv[1] = o; wk[o] = o", "we[o] = {o}",
  "local function deep(n) local a, b, c = o, n, {}; if n > 0 then return (deep(n - 1)) end return a end; V(deep(60))",
  "coroutine.wrap(function() local function d(n) if n > 0 then return 1 + d(n - 1) end return 0 end; d(50) end)()",
  "error('CAUGHT')",
}
-- changes that show in the output (exact programs: finalizers run at known points)
if EXACT then for _, f in ipairs{
  "leaf = function(x) return x * 3 + o.id end", "leaf = function(x) return x * 0.5 end", "leaf = math.abs",
  "leaf2 = function(p) return p.id - o.id end", "cls.m = function(p, k) return p.id * k end", "cls.m = function(p, k) return k + 0.25 end",
  "cls.c = o.id", "cls.c = 0.5", "fa[nfin % 12 + 1] = nfin", "fa[nfin % 12 + 1] = -0.75", "arr[nfin % 12 + 1] = mkf(o.id + 50)",
  "arr[nfin % 12 + 1].x = nfin", "arr[2].y = 2.5", "u2 = u2 + 0.5", "u3 = nfin", "u1 = o.id", "u2 = nfin", "t1 = mkf(o.id)", "t2 = o; t2.x = 1",
  "setmetatable(objs[nfin % 12 + 1], {__index = {m = function(p, k) return -k end, c = 1}})", "for j = 13, 40 do arr[j] = mkf(j) end",
  "for j = 1, 20 do objs[nfin % 12 + 1]['f' .. j] = j end", "objs[nfin % 12 + 1].c = o.id", "t3 = setmetatable(mk(o.id), {__index = function(_, k) return k end, __newindex = function(t, k, v) rawset(t, k, v) end})",
  "getmetatable(wv).__mode = 'k'", "for _, f in next, fs do pcall(debug.setupvalue, f, 1, mk(o.id)) end", "debug.setlocal(2, 1, nfin)", "debug.setlocal(3, 2, 0.5)", "debug.setlocal(2, 3, o)", "debug.setlocal(3, 7, nfin)", "debug.setlocal(2, 8, o.id)", "debug.setlocal(2, 9, 0.25)",
  "fs[1], fs[2], fs[3] = fs[2], fs[3], fs[1]", "u1 = o; o.sub[2] = u1",
} do FINS[#FINS + 1] = f; FINS[#FINS + 1] = f end end
-- lua_upvaluejoin in generational mode: not both in one program.  Lua 5.5.1
-- has a bug there: the barrier marks the upvalue and its value, which stays
-- "new"; stored into an old table it then needs no barrier, and is freed.
local JOIN = EXACT or seed % 4 == 0
local BOTH = os.getenv("GCFUZZ_JOIN")  -- (both all the same)

local gcs = EXACT and {"cg()", "cg(); cg()", "fail()", "fail()", "if i % 3 == 0 then cg() end", "if i % 5 == 0 then cg('generational'); cg(); cg('incremental'); cg() end", "cg('collect')"}
  or {"cg('step', 0)", "cg('step', 1)", "cg('step', 200)", "if i % 4 == 0 then cg() end", "gcst(i)", "gcst(i + 3)", "gcst(i * 7)", "chk()", "fail()", "fail()",
      "if i % 6 == 0 then mode('generational') end", "if i % 7 == 0 then mode('incremental') end",
      "if i % 5 == 0 then cg('stop') elseif i % 5 == 2 then cg('restart') end", "cg('param', 'minormul', i % 30 + 1)", "cg('param', 'pause', 100 + i)",
      "cg('param', 'stepsize', i % 5)", "cg('count')", "O(cg('isrunning') ~= nil)"}
local function gc() return pick(gcs) end
local function lim() return R(3) == 1 and F("if i %% %d == %d then ", R(2, 5), R(0, 1)) or "do " end

local stmts
stmts = {
  -- barriers: fields, items, new keys, appends, lists, metatables
  function() return F("%s.%s = %s", strong(), pick(FLD), obj()) end,
  function() return F("local o = %s; %s.%s = o; %s; O(V(o))", obj(), strong(), pick(FLD), gc()) end,
  function() return F("O(V(%s.%s))", strong(), pick(FLD)) end,
  function() return F("%s.%s = nil", strong(), pick(FLD)) end,
  function() return F("arr[i %% 12 + 1] = mkf(i %% 12 + 1)") end,
  function() return F("objs[i %% 12 + 1] = setmetatable(mkf(i %% 12 + 1), %s)", pick{"cls", "cls", "{__index = cls}", "{__index = cls, __gc = fin}"}) end,
  function() return F("local q = {}; for j = 1, %d do q[%s] = mk(j); %s end; for j = 1, #q do V(q[j]) end; O(#q); %s.%s = q[%d]",
     R(3, 20), pick{"j", "#q + 1"}, R(2) == 1 and gc() or "", strong(), pick(FLD), R(3)) end,
  function() return F("local q = {}; for j = 1, %d do table.insert(q, %s mk(j)) end; %s; O(V(table.remove(q%s))); for j = 1, #q do V(q[j]) end", R(3, 12), pick{"", "1,", "#q + 1,"}, gc(), pick{"", ", 1", ", 2"}) end,
  function() return F("%s['k' .. i %% %d] = %s", strong(), R(2, 9), pick{"mk(i)", "nil", "i", "'s' .. i", "mk(i)"}) end,
  function() return F("O(V(%s['k' .. i %% %d]))", strong(), R(2, 9)) end,
  function() return F("local q = {%s, %s, mk(i), unpack(arr)}; %s; O(V(q[3]) + #q)", obj(), obj(), gc()) end,
  function() return F("local q = {x = mk(i), y = {mk(i + 1)}, [i] = %s}; %s; O(V(q.x)); O(V(q.y[1])); O(V(q[i]))", obj(), gc()) end,
  function() return F("local m = {__index = {v = mk(i)}}; setmetatable(t3, m); m = nil; %s; O(V(t3.v))", gc()) end,
  function() return "setmetatable(t3, nil)" end,
  function() return F("rawset(%s, '%s', %s)", strong(), pick(FLD), obj()) end,
  -- typed code
  function() return "u2 = u2 + 1; u3 = u3 + 0.5" end,
  function() return "local s = 0.0; for j = 1, 12 do s = s + fa[j] end; O(s)" end,
  function() return F("local s = 0; for j = 1, 12 do local o = arr[j]; s = s + o.x; o.y = o.y + 1; %s end; O(s)", R(3) == 1 and "if j == 6 then " .. gc() .. " end" or "") end,
  function() return F("local s = 0; for j = 1, 12 do local o = objs[j]; s = s + o:m(j) + o.c; %s end; O(s)", R(2) == 1 and gc() or "") end,
  function() return F("local s = 0; for j = 1, 12 do s = s + leaf(j); %s end; O(s)", R(2) == 1 and lim():gsub("i %%", "j %%") .. gc() .. " end" or "") end,
  function() return F("local s = 0; for j = 1, 12 do s = s + leaf2(arr[j]); %s end; O(s)", R(2) == 1 and gc() or "") end,
  function() return "for j = 1, 12 do local o = arr[j]; o.x, o.y = o.x + 1, o.y; o.x = o.x - 1 end" end,
  function() return F("local a, b = mk(i), mkf(i); for j = 1, 5 do a, b = b, a; a.x = j; b.n = a; %s end; O(V(a)); O(V(b.n))", gc()) end,
  function() return "local p = arr[1]; for j = 2, 12 do local q = arr[j]; p.next = q; q.prev = p; p = q end; O(V(arr[1].next.next.prev))" end,
  -- upvalues and closures
  function() return F("u1 = %s", obj()) end,
  function() return F("u1 = {id = i, tag = 'o' .. i, sub = {i}}; %s; O(V(u1))", gc()) end,
  function() return "O(V(u1))" end,
  function() return F("local v = %s; fs[i %% 6 + 1] = function(x) if x then v = x end return v end; %s", pick{"mk(i)", "mk(i)", "i", "'s' .. i"}, gc()) end,
  function() return F("local f = fs[%d]; if f then %s; O(V(f())) end", R(6), R(2) == 1 and F("f(%s)", obj()) or gc()) end,
  function() return F("local v = mk(i); local g, s = function() return v end, function(x) v = x end; s(%s); v = {id = i, tag = 'o' .. i, sub = {i}}; %s; O(V(g())); fs[%d] = g", obj(), gc(), R(6)) end,
  function() return F("local fl = {}; for j = 1, 5 do local v = mk(j); fl[j] = function() v = {id = v.id, tag = v.tag, sub = v.sub}; return v end; %s end; for j = 1, 5 do O(V(fl[j]())) end", R(2) == 1 and gc() or R(2) == 1 and "if j == 3 then break end; fl[4], fl[5] = fl[1], fl[1]" or "") end,
  function() return F("local f, g = fs[%d], fs[%d]; if f and g then debug.upvaluejoin(f, 1, g, 1); %s; O(V(f())) end", R(6), R(6), gc()) end,
  function() return "setu(mk(i)); O(V(getu()))" end,
  function() return F("debug.setupvalue(getu, 1, %s); O(V(u1))", obj()) end,
  function() return F("local v = %s; local f = function() return v end; debug.upvaluejoin(getu, 1, f, 1); %s; O(V(getu())); debug.upvaluejoin(getu, 1, setu, 1)", obj(), gc()) end,
  function() return "fs[i % 6 + 1] = nil" end,
  -- weak tables
  function() return EXACT and "wv[i % 7 + 1] = mk(i)" or "wv[i % 7 + 1] = mk(i); V(wv[1])" end,
  function() return "local o = wv[i % 7 + 1]; if o then V(o); t1.a = o end; o = nil" end,
  function() return "wk[mk(i)] = mk(i); wk[t1] = i; O(wk[t1])" end,
  function() return "wv['s' .. i % 4] = mk(i); wv.x = u1; O(V(wv.x))" end,
  function() return "local k = mk(i); we[k] = {k}; we[t2] = {we[k], k}; k = nil; " .. gc() .. "; O(V(we[t2] and we[t2][2]))" end,
  function() return "local a, b, c = {}, {}, mk(i); we[a] = b; we[b] = c; b, c = nil, nil; " .. gc() .. "; O(V(we[we[a]]))" end,
  function() return "local s = 0; for j = 1, 7 do local o = wv[j]; if o then s = s + V(o) * 0 end end; O(s)" end,
  function() return F("getmetatable(%s).__mode = %s", pick{"wk", "wv", "we"}, pick{"'k'", "'v'", "'kv'", "nil"}) end,
  function() return "getmetatable(wk).__mode = 'k'; getmetatable(wv).__mode = 'v'; getmetatable(we).__mode = 'k'" end,
  function() return "for j = 1, 9 do wv[j] = {j} end; " .. gc() .. "; for j = 1, 9 do wv[j] = nil end" end,
  -- finalizers
  function() return F("%s setmetatable(mk(i), {__gc = function(o) busy = true; nfin = nfin + 1; %s; busy = false end}) end", lim(), pick(FINS)) end,
  function() return F("%s setmetatable(mk(i), {__gc = function(o) busy = true; nfin = nfin + 1; %s; busy = false end}) end; %s", lim(), pick(FINS), gc()) end,
  function() return F("local m = {}; local o = setmetatable(mk(i), m); m.__gc = fin; %s o = nil", R(2) == 1 and "setmetatable(o, m);" or "") end,
  function() return "RES[i % 5 + 1] = nil; for j = 1, 20 do if RES[j] then V(RES[j]) end end" end,
  function() return "setmetatable(mk(i), {__gc = i % 2 == 0 and fin or true})" end,
  -- functions made by load, dropped
  function() return F("leaf = load('local k = ...; return function(x) return x * 2 + k end')(1)%s", pick{"", "; O(leaf(3))"}) end,
  function() return F("local f = load('local a = ...; return function(o, n) local s = 0; for j = 1, n do s = s + a(o) end; return s end')(leaf2); O(f(%s, 9)); f = nil; %s", pick{"arr[2]", "t1", "mk(i)"}, gc()) end,
  function() return "leaf2 = load('return function(o) return o.id + 1 end')(); " .. gc() end,
  -- coroutines: open upvalues of suspended and dead ones
  function() return F([[local c = %d; if not cos[c] then
      local g, s
      local co = coroutine.wrap(function() local x, y = mk(i), leaf; g = function() return x end; s = function(v) x = v end
        for j = 1, 4 do x = mk(j + 20); coroutine.yield(y(j)); V(x) end; return 0 end)
      co(); cos[c] = {co, g, s}
    end]], R(3)) end,
  function() return F("local c = cos[%d]; if c then c[3](%s); %s; O(V(c[2]())) end", R(3), obj(), gc()) end,
  function() return F("local c = cos[%d]; if c and c[1] then local r = c[1](); O(r); if r == 0 then c[1] = nil end end", R(3)) end,
  function() return F("local k = %d; local c = cos[k]; if c then c[1] = nil; %s; O(V(c[2]())); c[3](mk(i)); %s; O(V(c[2]())); cos[k] = nil end", R(3), gc(), gc()) end,
  -- strings, varargs, to-be-closed
  function() return F("local s = 'a' .. i .. ('x'):rep(i %% 50); %s; O(#s); %s.s = s", gc(), strong()) end,
  function() return "O(string.format('%s:%d', 'q' .. i, i)); O(('abc' .. i):sub(2, 4)); O(type(t1)); O(table.concat({'a', 'b' .. i}, ','))" end,
  function() return F("O(V((function(...) local a, b = ...; %s; return select(2, ...) end)(mk(i), mk(i + 1), %s)))", gc(), obj()) end,
  function() return F("local r; do local c <close> = setmetatable({}, {__close = function() r = u1; %s end}) end; O(V(r))", gc()) end,
  function() return gc() end, function() return gc() end,
}

local nf = R(2, 4)
local per = math.max(3, NST // nf // 2)
for k = 1, nf do
  local pre = R(2) == 1 and "local l1, l2 = mk(1), 0.5; local lf = function(v) if v then l1 = v end return l1 end\n" or "local l1, l2 = mk(1), 0.5; local lf = V\n"
  print(F("local function f%d(it)\n  %s  for i = it, it + %d do", k, pre, R(3, 8)))
  for _ = 1, R(per // 2 + 1, per) do
    local s = pick(stmts)()
    if s:find("upvaluejoin") and not JOIN and not BOTH then s = "u1 = mk(i)" end
    if not EXACT and JOIN and not BOTH then s = s:gsub("mode%('generational'%)", "cg('step', 9)") end
    if R(6) == 1 then s = F("if i %% %d == 0 then %s end", R(2, 4), s) end
    if R(8) == 1 then s = s .. "; l1 = mk(i); l2 = l2 + 1; O(V(l1))" end
    if R(12) == 1 then s = s .. "; lf(mk(i)); O(V(l1))" end
    print("    do " .. s:gsub("O%(V%(", "OV(V(") .. " end")
    if not EXACT and R(3) == 1 then print("    chk()") end
  end
  print("  end\n  OV(V(l1)); O(l2)\nend")
end
print(F("for it = 1, %d do", R(12, 40)))
for k = 1, nf do print(F("  E(f%d, it)", k)) end
print([[
  if EXACT then
    cg("generational"); cg("incremental"); cg()
    getmetatable(wk).__mode = 'k'; getmetatable(wv).__mode = 'v'; getmetatable(we).__mode = 'k'; cg()
    O("W" .. count(wk) .. " " .. count(wv) .. " " .. count(we) .. " " .. nfin)
  end
  if it % 9 == 0 then reset() end
end
busy = true
print(nout, table.concat(out, " ", 1, math.min(nout, 3999)))
if not EXACT then cg("restart") end
]])
-- the functions again, compiled by now, from finalizers that lua_close runs
print("CLOSE1 = setmetatable(mk(1), {__gc = function(o) V(o); nout = 0; out = {}")
for k = 1, nf do print(F("  E(f%d, %d)", k, k)) end
print("  if EXACT then print(nout, table.concat(out, ' ')) end end})")
print("CLOSE2 = setmetatable(mk(2), {__gc = function(o) V(o); V(CLOSE1); for k = 1, 99 do V(u1); V(leaf2(o)) end end})")
