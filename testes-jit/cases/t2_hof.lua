-- Tier 2: functions with a loop over 'ipairs', and functions made just before
-- the call ('here'), inlined.  Those made in the running function have its
-- local variables as upvalues: slots, checked at each call.

local N = 400
local lists = { { 1, 2, 3 }, { 4, 5 }, {}, { 6, 7.5, 8, 9 }, { 1.5 } }

-- helpers with an 'ipairs' loop: to the end, left early, several results
local function sum (t) local s = 0; for _, v in ipairs(t) do s = s + v end return s end
local function find (t, x) for i, v in ipairs(t) do if v == x then return i end end return nil end
local function both (t, x)
  for i, v in ipairs(t) do if v > x then return i, v end end
  return 0, "none"
end
local function add (t, d) for i, v in ipairs(t) do t[i] = v + d end end
local function run (n, ls)
  local s, f, c = 0, 0, 0
  for i = 1, n do
    local t = ls[i % #ls + 1]
    s = s + sum(t)
    if find(t, 5) then f = f + find(t, 5) end
    local k, v = both(t, 4)
    c = c + k; if v ~= "none" then c = c + v end
    if i % 7 == 0 then add(t, i % 2 == 0 and 1 or -1) end
  end
  return s, f, c
end
print("ipairs", run(N, lists))
print("ipairs", run(N, lists))

-- other kinds of tables, holes, errors in the loop
local proxy = setmetatable({}, { __index = function (_, i) if i < 4 then return i * 10 end end })
print("proxy", run(N, { { 1, 2 }, proxy }))
print("hole", run(N, { { 1, 2, nil, 4 }, { 3 } }))
print("error", pcall(run, N, { { 1 }, { 2, "x" }, { 3 } }))
print("no table", select(2, pcall(run, N, { { 1 }, 5 })))
do  -- 'ipairs' is another function
  local old = ipairs
  ipairs = function (t) return function (_, i) if i < 3 then return i + 1, i end end, t, 0 end
  print("another ipairs", run(N, lists))
  ipairs = old
  print("back", run(N, lists))
end

-- functions made at the call: reads and stores of locals of the function
local function each (t, f) for i, v in ipairs(t) do f(v, i) end end
local function times (n, f) for i = 1, n do f(i) end end
local function map (t, f) local r = {}; for i, v in ipairs(t) do r[i] = f(v) end return r end
local function made (n, ls)
  local tot, cnt, last, k = 0, 0.5, nil, 3
  for i = 1, n do
    local t, loc = ls[i % #ls + 1], i
    each(t, function (v, j) tot = tot + v * k; last = j; loc = loc + 1 end)
    times(3, function (x) cnt = cnt + x + loc end)
    k = k % 5 + 1
    tot = tot + sum(map(t, function (v) return v + loc end))
    ;(function () k = k + 1 end)()
    if i % 50 == 0 then cnt = cnt // 1 end
  end
  return tot, cnt, last, k
end
print("made", made(N, lists))
print("made", made(N, { { 1.5, 2 }, { "3" } }))
print("made error", pcall(made, N, { { 1 }, { {} } }))

-- another closure of the same function at the call: its variables are others
local kept
local function same (n, use)
  local x, s = 0, 0
  for i = 1, n do
    local f = function () x = x + 1; return x end
    if use and i % 3 == 0 then f = kept end
    kept = kept or f
    s = s + f()
  end
  return x, s
end
for _ = 1, 3 do print("own", same(N)) end
print("others", same(N, true)); print("others", same(N, true)); print("kept", kept())
-- the variable ends before the last call; the slot is another's then
local function ended (n)
  local s = 0
  for i = 1, n do
    local f
    do local x = i; f = function (d) x = x + d; return x end; s = s + f(1) end
    do local y = 1000; s = s + f(2) + y end
  end
  return s
end
print("ended", ended(N)); print("ended", ended(N))
-- joined with another variable, by a C function between two calls
local z = 100
local function other () return z end
local function joined (n, when)
  local x, s = 0, 0
  for i = 1, n do
    local f = function (d) x = x + d; return x end
    s = s + f(1)
    local c = i == when and debug.upvaluejoin or math.max
    if i == when then c(f, 1, other, 1) else c(i, 1) end
    s = s + f(10)
  end
  return x, s
end
print("joined", joined(N), z); print("joined", joined(N, N - 3)); print("z", z)
-- upvalues of the function that makes it, and in two levels
local up = 0
local function outer (n)
  local a = 1
  for i = 1, n do
    each({ i, i + 1 }, function (v)
      up = up + v
      each({ v }, function (w) a = a + w; up = up - 1 end)
    end)
  end
  return a, up
end
print("levels", outer(N)); print("levels", outer(N))
-- recursion: the variables of the other activations
local function rec (d, n)
  local x = d
  for i = 1, n do
    times(2, function (k) x = x + k end)
    if d > 0 and i == n then x = x + rec(d - 1, n) end
  end
  return x
end
print("rec", rec(3, 60)); print("rec", rec(3, 60))
-- what is seen from outside: an error's place, locals, a yield in the loop
local function where (n)
  local x = 0
  for i = 1, n do
    each({ i }, function (v) x = x + v; if i == n then error("here " .. x) end end)
  end
end
for _ = 1, 3 do print(pcall(where, 100)) end
local co = coroutine.wrap(function ()
  local x = 0
  for i = 1, 200 do
    each({ i, 2 }, function (v) x = x + v; if x % 97 == 0 then coroutine.yield(x) end end)
  end
  return "end", x
end)
for _ = 1, 4 do print("yield", co()) end
-- 'return r(n)' of a function made here, where the slot had a builtin before
local function fill () local a, b, c, d, e, f = math.ceil, math.ceil, math.ceil, math.ceil, math.ceil, math.ceil end
local function tail (x)
  local function r (n) if n == 0 then return x end return (r(n - 1)) end
  return r(9)
end
for i = 1, 40 do fill(); if tail(i) ~= i then print("tail", i) end end
print("tail", tail(1.5))
