-- tier 2: the invariant half of the inline guard (stack room, CallInfo,
-- hooks, region enabled) is checked at region entry and after call-outs
-- only: call-outs in the loop set a call hook (the inlined callee must
-- then be called for real and seen by the hook), grow the stack, shrink
-- the CallInfo list, free the inlined Proto; fresh coroutines with small
-- stacks run the loop
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, ",") end

local function A(i, j) local ij = i + j - 1; return 1.0 / (ij * (ij - 1) * 0.5 + i) end
local ncalls = 0
local function hook() local info = debug.getinfo(2, "f"); if info.func == A then ncalls = ncalls + 1 end end
local function deep(n) if n == 0 then return 0 end; return 1 + deep(n - 1) end

local function CO(k, j)
  if k == 1 and j == 30 then debug.sethook(hook, "c") end
  if k == 1 and j == 60 then debug.sethook() end
  if k == 2 and j == 40 then P("deep", deep(3000)) end
  if k == 3 and j == 50 or k == 4 and j % 7 == 0 then collectgarbage(); collectgarbage() end
  return j
end

local function sum(x, n, k)
  local a = 0
  for j = 1, n do
    a = a + x[j] * A(k, j)
    CO(k, j)
  end
  return a
end
local tf = {}; for i = 1, 200 do tf[i] = i * 0.5 end
for rep = 1, 3 do
  for k = 1, 4 do ncalls = 0; P(k, sum(tf, 100, k), ncalls) end
end
-- in coroutines (small fresh stacks, no CallInfo above)
for rep = 1, 4 do
  local co = coroutine.wrap(function (n) return sum(tf, n, 5) end)
  P(co(150))
  co = coroutine.wrap(function (n) local function r(d) if d == 0 then return sum(tf, n, 5) end; return r(d - 1) end; return r(rep * 50) end)
  P(co(150))
end
for _, l in ipairs(out) do print(l) end
