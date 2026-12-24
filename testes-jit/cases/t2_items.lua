-- loops that read a[i] by their index: the items are checked once, before
-- the second iteration ('items', ljit_r_tr.c).  Everything that may change an item, its
-- type or the array while the loop runs must be seen

local out = {}
local function p (...)
  local t = table.pack(...)
  for i = 1, t.n do
    t[i] = math.type(t[i]) == "float" and string.format("%.14g", t[i])
           or tostring(t[i])
  end
  out[#out + 1] = table.concat(t, " ")
end
local function report (name)
  -- every result must be the same as the first ones: runs of equal lines
  local last, n = nil, 0
  for i = 1, #out do
    if out[i] ~= last then
      if last then print(name, n, last) end
      last, n = out[i], 0
    end
    n = n + 1
  end
  print(name, n, last)
  out = {}
end

local N <const> = 40
local function floats (n) local t = {}; for i = 1, n do t[i] = i + 0.5 end return t end
local function ints (n) local t = {}; for i = 1, n do t[i] = 3 * i end return t end
-- The first half of the runs is 'early': what makes a check fail comes after
-- the code was compiled with it (a check that fails is not made again)
local late
-- (a new function for each test, which has not learned anything)
local sum
-- (a call from C does not go to the region of a function)
local function call (a, lo, hi, s) return (sum(a, lo, hi, s)) end
local function rep (name, f, mk, ...)
  sum = load[[return function (a, lo, hi, s)
    for i = lo, hi do s = s + a[i] end
    return s end]]()
  for r = 1, 200 do late = r > 100; p(pcall(f, mk(N), ...)) end
  report(name)
end

rep("sum floats", function (a) return sum(a, 1, #a, 0.0) end, floats)
rep("sum ints", function (a) return sum(a, 1, #a, 0) end, ints)
rep("past the end", function (a) return (select(2, pcall(call, a, 1, #a + 1, 0.0))) end, floats)
rep("from 0", function (a) a[0] = 7.25; return sum(a, 0, #a, 0.0) end, floats)
rep("from -3", function (a) for i = -3, 0 do a[i] = 0.125 end; return sum(a, -3, #a, 0.0) end, floats)
rep("empty", function (a) return sum(a, 5, 4, 0.0), sum(a, N, N, 0.0), sum(a, N - 1, N, 0.0) end, floats)
rep("extremes", function (a)
  a[math.maxinteger] = 1.5; a[math.mininteger] = 2.5
  return sum(a, math.maxinteger, math.maxinteger, 0.0),
         sum(a, math.mininteger, math.mininteger, 0.0),
         pcall(call, a, math.maxinteger - 1, math.maxinteger, 0.0) end, floats)

local function step (a, k) local s = 0.0; for i = 1, #a, k do s = s + a[i] end return s end
rep("steps", function (a) return step(a, 1), step(a, 2), step(a, 7) end, floats)
local function down (a) local s = 0.0; for i = #a, 1, -1 do s = s * 0.5 + a[i] end return s end
rep("down", down, floats)
rep("step 2, late string", function (a) if late then a[N - 1] = "8" end; return step(a, 2) end, floats)
rep("step 2, late int", function (a) if late then a[N - 1] = 3 end; return step(a, 2) end, floats)
rep("step -1, first int", function (a) if late then a[1] = 3 end; return down(a) end, floats)

for _, at in ipairs{1, 2, 3, 8, 9, 10, 17, N - 1, N} do   -- one item differs
  rep("odd item " .. at, function (a) if late then a[at] = at end; return sum(a, 1, #a, 0.0) end, floats)
  rep("odd string " .. at, function (a) if late then a[at] = "8" end; return sum(a, 1, #a, 0.0) end, floats)
  rep("hole " .. at, function (a) if late then a[at] = nil end; return (pcall(call, a, 1, N, 0.0)) end, floats)
end
for _, at in ipairs{16, 33, 48, 64, 65, 97} do   -- the same in a long array
  rep("long, odd item " .. at, function (a)
    a = floats(100); if late then a[at] = at end; return sum(a, 1, #a, 0.0) end, floats)
end
for _, at in ipairs{1, 8, 9, 12, 13, 20} do   -- between 8 and 32 of them
  rep("short, odd item " .. at, function (a)
    a = floats(20); if late then a[at] = at end; return sum(a, 1, #a, 0.0) end, floats)
end

-- stores in the loop
local function setsame (a) local s = 0.0; for i = 1, #a do s = s + a[i]; a[i] = s end return s, a[N] end
rep("store, same type", setsame, floats)
local function ahead (a, b, v) local s = 0.0
  for i = 1, N - 1 do s = s + a[i]; b[i + 1] = v end return s, a[N], math.type(a[N]) end
rep("alias, float", function (a) return ahead(a, a, 0.25) end, floats)
rep("alias, int", function (a) return ahead(a, a, 2) end, floats)
rep("alias, string", function (a) return ahead(a, a, "4") end, floats)
rep("alias, nil", function (a) return pcall(ahead, a, a, nil) end, floats)
rep("no alias", function (a) return ahead(a, {}, 2) end, floats)
local function aheadi (a, b) local s = 0
  for i = 1, N - 1 do s = s + a[i]; b[i + 1] = s * 0.5 end return s end
rep("ints, float stored", function (a) return aheadi(a, a) end, ints)
local function kset (a, b) local s = 0.0
  for i = 1, N do s = s + a[i]; b[20] = 7 end return s end
rep("constant key", function (a) return kset(a, a) end, floats)
local function grow (a, n) local s = 0.0
  for i = 1, n do s = s + a[i]; a[#a + 1] = s; end return s, #a end
rep("append", function (a) return grow(a, N) end, floats)
local function push (a) local s = 0.0
  for i = 1, N do s = s + a[i]; a[N + i] = i end return s, #a end
rep("append by index", push, floats)

-- two loops one after the other, their variables in the same slots
local function seq (a, n, m) local s = 0.0
  for i = 1, n do s = s + a[i] end
  for i = 1, m do s = s + a[i] end return s end
rep("second loop longer", function (a) if late then a[30] = "5" end; return seq(a, 9, N) end, floats)
rep("second loop past the end", function (a) return (pcall(seq, a, 9, N + 1)) end, floats)
local function seqn (a, m) local s = 0.0
  for k = 1, 6 do
    for i = 1, 4 * k do s = s + a[i] end
    for i = 1, m do s = s + a[i] end
  end return s end
rep("second loop longer, nested", function (a) if late then a[30] = 5 end; return seqn(a, N) end, floats)
local function outer (a) local s = 0.0  -- the range grows with each run
  for k = 1, N do for i = k, k + (k & 7) do s = s + (i <= N and a[i] or 0) end end return s end
rep("ranges of an inner loop", function (a) if late then a[N - 3] = 1 end; return outer(a) end, floats)
local function tri (a) local s = 0.0
  for k = 1, N do for i = 1, k do s = s + a[i] end end return s end
rep("triangle", function (a) if late then a[25] = "1" end; return tri(a) end, floats)

-- the sum is an integer before the inner loop's first item and a float after
-- it: the code after the loop is only reached from its end then, and the loop
-- starts again with a longer range
local function tri0 (a, n)
  local s = 0
  for k = 1, n do for i = 1, k do s = s + a[i] end end
  return s
end
rep("triangle, int start", function (a) if late then a[25] = 1 end; return tri0(a, N) end, floats)
rep("triangle, int start, string", function (a) if late then a[25] = "1" end; return tri0(a, N) end, floats)
rep("triangle, int start, hole", function (a) if late then a[N] = nil end; return pcall(tri0, a, N) end, floats)

-- the array is full and the bytes after its tags are those of a float: they
-- are left from strings that take a block of the size of the array's
-- (32 + 47 + 1 bytes, and 8 * 8 + 4 + 8)
rep("past a full array", function (a)
  if late then
    local t = {}
    for i = 1, 400 do t[i] = string.rep("\x13", 47) end
    t = nil; collectgarbage()
    for k = 1, 30 do  -- (the first ones may get the memory of old arrays)
      a = table.create(8); t = {a, t}
      for i = 1, 8 do a[i] = i + 0.5 end
    end
    for j = 1, 3 do pcall(call, a, 1, 8, 0.0) end
    return (pcall(call, a, 1, 10, 0.0))
  end
  -- (the collector may have made the stack smaller; a call that makes it grow
  -- does not go to the region)
  for j = 1, 3 do pcall(call, a, 1, 8, 0.0) end
  return call(a, 1, 8, 0.0)
end, floats)
rep("far from the array", function (a)
  if late then return (pcall(call, a, 1 << 40, (1 << 40) + 9, 0.0)) end
  return call(a, 1, 10, 0.0)
end, floats)

-- a store on one of two ways
local function cond (a, b, at) local s = 0.0
  for i = 1, N - 1 do
    s = s + a[i]
    if i % at == 0 then b[i + 1] = i else s = s + 1.0 end
    s = s + a[i]
  end return s end
rep("store on one way", function (a) return cond(a, a, 7) end, floats)
rep("store on one way, never", function (a) return cond(a, a, 1000) end, floats)
local function cond2 (a, b, at) local s = 0.0
  for i = 1, N - 1 do
    if i == at then b[i + 1] = "7" end
    s = s + a[i]
  end return s end
rep("store on one way, string", function (a) return cond2(a, a, 11) end, floats)

-- the table changes
local function other (a, b) local s, t = 0.0, a
  for i = 1, N do s = s + t[i]; if i == 20 then t = b end end return s end
rep("another table", function (a) return other(a, ints(N)) end, floats)
rep("another, shorter", function (a) return pcall(other, a, {}) end, floats)

-- code that runs in between: metamethods, calls, finalizers, hooks
local function mm (a, q) local s = 0.0
  for i = 1, N do s = s + a[i]; s = s + (q[i] or 0.0) end return s end
rep("__index", function (a)
  return mm(a, setmetatable({}, {__index = function (_, i)
    if i == 10 then a[30] = 5 elseif i == 11 then a[31] = "2" end; return 0.5 end})) end, floats)
rep("__index shrinks", function (a)
  return pcall(mm, a, setmetatable({}, {__index = function (_, i)
    if i == 10 then for k = 12, N do a[k] = nil end; for k = 1, 99 do a["x" .. k] = k end end
    return 0.5 end})) end, floats)
local function add (a, q) local s, q1 = 0.0, q
  for i = 1, N do s = s + a[i]; local _ = q1 + 1 end return s end
rep("__add", function (a) local c = 0
  return add(a, setmetatable({}, {__add = function () c = c + 1
    if c == 7 then a[20] = 1 end; return 0 end})) end, floats)
local function call (a, f) local s = 0.0
  for i = 1, N do s = s + a[i]; f(a, i) end return s end
rep("call", function (a) return call(a, function (t, i) if i == 9 then t[25] = "1" end end) end, floats)
local up
local function poke (i) if i == 30 then up[35] = 4 end end
local function inl () local s, a = 0.0, up; for i = 1, N do s = s + a[i]; poke(i) end return s end
rep("inlined store", function (a) up = a; return inl() end, floats)
local function gc (a) local s = 0.0
  for i = 1, N do
    s = s + a[i]
    if i == 12 then setmetatable({}, {__gc = function () a[33] = "3" end}); collectgarbage() end
  end return s end
for r = 1, 60 do p(gc(floats(N))) end report("finalizer")
local function co (a) local s = 0.0
  for i = 1, N do s = s + a[i]; if i == 15 then coroutine.yield() end end return s end
rep("coroutine", function (a) local w = coroutine.wrap(co); w(a); a[22] = 22; return w() end, floats)
rep("hook", function (a)
  local n = 0
  debug.sethook(function () n = n + 1; if n == 9 then a[N] = 1000 end end, "", 11)
  local s = sum(a, 1, N, 0.0); debug.sethook(); return n > 0 end, floats)
rep("setlocal", function (a)
  local function f (b) local s = 0.0
    for i = 1, N do s = s + b[i]; if i == 10 then debug.setlocal(1, 1, up) end end return s end
  up = ints(N); return f(a) end, floats)

-- ways out and nested loops
local function brk (a) local s = 0.0
  for i = 1, 99 do s = s + a[i]; if i == N then break end end return s end
rep("break", brk, floats)
local function cont (a) local s = 0.0
  for i = 1, N do if a[i] < 9 then goto c end; s = s + a[i]; ::c:: end return s end
rep("continue", cont, floats)
local function mat (m) local s = 0.0
  for i = 1, #m do local r = m[i]; for j = 1, #r do s = s + r[j] * m[j][i] end end return s end
rep("matrix", function () local m = {}; for i = 1, 12 do m[i] = floats(12) end
  m[7][7] = 7; return mat(m) end, floats)
local function two (a, b) local s = 0.0; for i = 1, N do s = s + a[i] * b[i] end return s end
rep("two, one short", function (a) local b = floats(N); b[N] = nil; return pcall(two, a, b) end, floats)
rep("two, int and float", function (a) return two(a, ints(N)), two(ints(N), a), two(a, a) end, floats)
local function idx (a) local s = 0.0
  for i = 1, N do local k = i; s = s + a[k]; k = 3; s = s + a[k] end return s end
rep("copied index", idx, floats)

-- the table in another slot than the one the access names
local function cp (a) local s = 0.0
  for i = 1, N do local b = a; s = s + b[i]; b[i] = s end return s + a[N] end
rep("copied table", cp, floats)
local function cpw (a, c) local s = 0.0
  for i = 1, N do local b = a; if i == 20 then a = c end; s = s + b[i] + a[i] end
  return s end
rep("copied table, other after it", function (a)
  local c = floats(N); if late then c[30] = 30 end; return cpw(a, c) end, floats)
local function item (t, k) return t[k] end
local function put (t, k, v) t[k] = v end
local function acc (a) local s = 0.0
  for i = 1, N do s = s + item(a, i); put(a, i, s) end return s + a[N] end
rep("inlined access", acc, floats)
local function acc2 (a, c) local s = 0.0
  for i = 1, N do s = s + item(a, i) * item(c, i); put(a, i, s) end return s end
rep("inlined access, two", function (a)
  local c = floats(N); if late then c[30] = "30" end; return acc2(a, c) end, floats)
local u1, u2
local function upv () local s = 0.0
  for i = 1, N do s = s + u1[i] * u2[i]; if i == 20 then u1 = u2 end end return s end
rep("upvalues", function (a) u1, u2 = a, floats(N); if late then u2[30] = 30 end
  return upv() end, floats)
