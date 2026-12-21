-- tier 2: loops given up for good. Their tier-1 back-edge (JMP__back or
-- FORLOOP) and FORPREP lose the probe and jump to the loop head directly;
-- the loop must keep running the same: a loop with a call that is not
-- inlined (rejected at once), a loop whose region keeps deopting until
-- the retries are spent (types and table shapes changing between calls
-- and mid-loop), a callee that is compiled only after the loop first
-- runs, while/repeat loops, hooks and errors after the probe is gone,
-- float and integer loops through the same FORPREP.
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, ",") end

-- 1. a call that is never inlined: rejected for good on the first back-edge
local function ext(x) local t = {x}; return #t + x end
local function withcall(n, a)
  local s = a
  for i = 1, n do s = s + ext(i) * 2 end
  local j = 0
  while j < n do j = j + 1; s = s - ext(j) end
  return s
end
for rep = 1, 30 do
  local r = withcall(200 + rep, (rep % 3 == 0) and 0.5 or 1)
  if rep % 10 == 0 then P("call", rep, r) end
end

-- 2. a region that keeps deopting (the slot alternates int/float/false
-- mid-loop); after the retries the loop runs plain tier 1
local vals = {}
local function deopty(n, k)
  local s = 0
  for i = 1, n do
    local v = vals[i]
    if v then s = s + v * k else s = s + 1 end
  end
  return s
end
local total = 0
for rep = 1, 120 do
  for i = 1, 700 do
    local m = (i + rep) % 7
    if m == 0 then vals[i] = false elseif m == 1 then vals[i] = i + 0.5
    elseif m == 2 and rep % 2 == 0 then vals[i] = 2^53 else vals[i] = i end
  end
  total = total + deopty(700, (rep % 4 == 0) and 2.0 or 3)
end
P("deopt", total)

-- 3. a leaf callee called first from the loop (not compiled yet when the
-- loop first runs: the region is retried later)
local function leaf(a, b) return a * 2 + b end
local function callsleaf(n)
  local s = 0
  for i = 1, n do s = leaf(s % 1000, i) end
  return s
end
for rep = 1, 40 do
  local r = callsleaf(3000)
  if rep % 10 == 0 then P("leaf", rep, r) end
end

-- 4. after the probe is gone: hooks still see the loop, errors still
-- carry the right line, float and integer for loops share the FORPREP
local function fl(a, b, st)
  local s = 0
  for x = a, b, st do s = s + ext(x) end
  return s
end
for rep = 1, 40 do
  local r1 = fl(1, 300, 1)
  local r2 = fl(1.0, 300, 0.5)
  if rep % 20 == 0 then P("for", rep, r1, r2) end
end
local nl = 0
debug.sethook(function() nl = nl + 1 end, "l")
local hr = fl(1, 50, 1)
debug.sethook()
P("hook", hr, nl > 50)
local ok, err = pcall(fl, 1, 10, 0)
P("err", ok, err)
local ok2, err2 = pcall(function()
  local s = 0
  for i = 1, 400 do s = s + ext(i); if i == 399 then s = s + nil end end
  return s
end)
P("err2", ok2, (string.gsub(tostring(err2), "^.-:%d+: ", "")))

-- 5. repeat-until and goto loops with a call
local function rep_until(n)
  local i, s = 0, 0
  repeat i = i + 1; s = s + ext(i) until i >= n
  ::top::
  if i > 0 then i = i - 1; s = s + ext(i) % 3; goto top end
  return s
end
for rep = 1, 30 do
  local r = rep_until(100 + rep)
  if rep % 10 == 0 then P("repeat", rep, r) end
end

print(table.concat(out, "\n"))
