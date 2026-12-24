-- tier 2: Lua code that runs in the middle of a compiled loop, with the
-- loop's frame live, through a deopted instruction (an __index metamethod
-- at an array hole; a yield from it in a coroutine), changes the frame
-- before the next region entry, which must re-check everything:
-- (1) debug.setlocal on every slot of the loop's frame ('(for state)'
-- count, step, control variable, accumulators, the table) with values of
-- other types (float, string, NaN, -0.0, 1e300, large counts), in a loop
-- with an inlined callee; (2) a coroutine suspended mid-loop while the
-- resuming thread joins the inlined callee's upvalue to a closure
-- capturing the loop's written local, sets a local to a float, sets the
-- callee's upvalue to a float or switches the GC mode.  Every value is
-- printed.
-- dead temporaries only show in a run without debug information, where a region
-- stores them (no slot has a name there)
local STRIPPED = debug.getinfo(1, "l").currentline < 0
local function sq(x) return x*x+1 end
local which, newv
local mt = {__index = function(t, k)
  -- find the loop frame's locals
  local n = 1
  while true do
    local name, v = debug.getlocal(2, n)
    if not name then break end
    if n == which then debug.setlocal(2, n, newv); which = -1 end
    n = n + 1
  end
  return 0
end}
local function run(n, w, nv)
  which, newv = w, nv
  local t = setmetatable({}, mt)
  for i = 1, n do t[i] = i end
  t[n // 2] = nil
  local s = 0
  local acc = 1
  for i = 1, n do s = s + sq(t[i]) + i; acc = acc + 1 end
  return s, acc
end
-- list names once
do
  local nm = {}
  local mt2 = {__index = function() local k=1; while true do local a = debug.getlocal(2,k); if not a then break end; nm[#nm+1]=k..":"..a; k=k+1 end; return 0 end}
  local t = setmetatable({}, mt2)
  for i = 1, 3 do t[i] = i end; t[2] = nil
  local s = 0
  for i = 1, 3 do s = s + t[i] end
  print(table.concat(nm, " "))
end
for k = 1, 3 do print(pcall(run, 100, 0, 0)) end
for w = 1, 12 do
  local vals = {0, 7, -1, 2.5, 1e300, 1000, -1000, "x", -0.0, 0/0, 3.0}
  -- (for state) and i: integers (ltests asserts that the control
  -- variable of an integer loop is an integer)
  if w == 7 or w == 8 or w == 9 then vals = {0, 7, 1000, 1, 2, 3} end
  for _, nv in ipairs(vals) do
    print(w, nv, pcall(run, 100, w, nv))
  end
end

-- region in a coroutine; __index yields mid-loop (deopt); main then joins
-- upvalues/sets locals of the suspended loop frame, then resumes
local function mk()
  local base = 10
  local function inc(x) return x + base end   -- direct child, reads 'base'
  local probe = function() return base end
  local function run(t, n)
    local s, k = 0, 0
    local cap = function() return s end  -- captures s (written by loop)
    for i = 1, n do
      k = t[i]
      s = s + inc(k)
    end
    return s, k, cap()
  end
  return run, inc, probe
end
local run, inc, probe = mk()
local arr = {} for i = 1, 60 do arr[i] = i end
for r = 1, 3 do print(run(arr, 60)) end
local hole = setmetatable({}, {__index = function(t, i) return coroutine.yield(i) end})
for i = 1, 60 do hole[i] = i end
hole[20] = nil; hole[40] = nil
for mode = 1, 4 do
  local run, inc, probe = mk()
  for r = 1, 2 do run(arr, 60) end
  local co = coroutine.create(run)
  local ok, v = coroutine.resume(co, hole, 60)
  print("yield1", ok, v)
  -- the loop frame is level 2 of co (level 1: the __index function)
  local names = {}
  for j = 1, 20 do local nm, val = debug.getlocal(co, 2, j); if not nm then break end; names[#names+1] = nm.."="..(nm == "(temporary)" and not STRIPPED and "?" or type(val)=="number" and tostring(val) or type(val)) end
  print(table.concat(names, " "))
  if mode == 1 then
    -- join inc's upvalue 'base' to cap's upvalue 's' (the running loop's local)
    local cap = select(2, debug.getlocal(co, 2, 5))
    local nm5, v5 = debug.getlocal(co, 2, 5); print(nm5, type(v5))
    debug.upvaluejoin(inc, 1, cap, 1)
  elseif mode == 2 then
    debug.setlocal(co, 2, 3, 1.5)  -- s := float
  elseif mode == 3 then
    debug.setupvalue(inc, 1, 0.25)
  else
    collectgarbage("generational"); collectgarbage(); collectgarbage("incremental")
  end
  print("resume", coroutine.resume(co, 1000))
  print("resume", coroutine.resume(co, 2000))
end
