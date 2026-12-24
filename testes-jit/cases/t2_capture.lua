-- Tier 2: a function made by the running one, inlined into it: its upvalues
-- that are local variables of the running function are slots ('capture').
-- Each call checks that they are these variables, open ('lowcapture').

local N = 3000

-- reads and stores of all kinds; numbers, tables, strings
do
  local n, sum, name, cfg, hist = 0, 0.0, "a", { scale = 0.5, cnt = 0 }, {}
  local function add (x) sum = sum + x * cfg.scale; n = n + 1; cfg.cnt = n end
  local function get (i) return hist[i] or 0 end
  local function put (i, v) hist[i] = v; hist.last = name end
  local function both (i) add(i); return get(i) + n end
  local s = 0
  for r = 1, 40 do
    for i = 1, 100 do
      add(i); put(i, get(i) + 1); s = s + both(i)
      if i % 50 == 0 then name = name == "a" and "b" or "a"; n = n - 1 end
    end
  end
  print("kinds", n, sum, cfg.cnt, hist[7], hist.last, s)
end

-- the closure of another call of the function: its variables are others
local function run (fs, n, how)
  local x, y = 0, 0.5
  local function add (i) x = x + i; y = y + x; return y end
  fs[1] = fs[1] or add
  if how then how(add) end
  local s = 0
  for i = 1, n do s = s + fs[1](i) end
  return x, y, s, add, function () return x, y end
end
local gets = {}
local function show (name, ...)
  local x, y, s, add, get = run(...)
  gets[#gets + 1] = get
  print(name, x, y, s, get())
  return add
end
local first
for i = 1, 6 do first = show("own", {}, N) end
show("closed", { first }, N)
show("own again", {}, N)
print("the closed ones", gets[#gets - 2]())

-- the same, open: in a coroutine that waits, and in a frame below
local co = coroutine.wrap(function ()
  local x, y, s, add = run({}, 10, function (add)
    coroutine.yield(add)
  end)
  print("waited", x, y, s)
end)
local waiting = co()
show("of a coroutine", { waiting }, N)
co()
local below = 0
print("below", (run({}, 20, function (add)
  if below < 3 then below = below + 1; show("above", { add }, N) end
end)))

-- one of two upvalues joined with another variable
local x2 = 100
local function other () return x2 end
show("joined x", {}, N, function (f) debug.upvaluejoin(f, 1, other, 1) end)
show("joined y", {}, N, function (f) debug.upvaluejoin(f, 2, other, 1) end)
print("x2", x2)
show("both one", {}, N, function (f) debug.upvaluejoin(f, 2, f, 1) end)
do  -- joined while the loop runs, by a C function in it
  local function loop (n, when, f, a, g, b)
    local x, y, s = 1, 2, 0
    local function add (i) x = x + i; y = y + 1; return x - y end
    for i = 1, n do
      s = s + add(i)
      local c = when[i] and debug.upvaluejoin or math.abs
      if when[i] then c(add, 1, other, 1) else c(i) end
      s = s + add(i) + x
    end
    return x, y, s
  end
  for i = 1, 4 do print("late", loop(N, {})) end
  print("late join", loop(N, { [N // 2] = true }), x2)
end

-- variables of a loop's turn: a new one each time, and the old ones closed
do
  local fs, s = {}, 0
  for r = 1, 60 do
    for i = 1, 30 do
      local v = i
      local function inc () v = v + r; return v end
      s = s + inc() + inc() + v
      if r > 1 then s = s + fs[i]() end
      fs[i] = inc
    end
  end
  print("turns", s, fs[3](), fs[30]())
end

-- an error in the function: the variables are those of that moment
do
  local get
  local function work (t, n)
    local a, b = 0, 0
    local function step (i) a = a + 1; b = b + t[i]; a = a + 1 end
    get = function () return a, b end
    for i = 1, n do step(i) end
    return a, b
  end
  local t = {}
  for i = 1, N do t[i] = i end
  for i = 1, 4 do print("work", work(t, N)) end
  t[N - 7] = nil
  print("error", (pcall(work, t, N)), get())
  t[N - 7] = 1.5
  print("float", pcall(work, t, N))
end

-- functions made for a call, with upvalues at two levels
do
  local up = 3
  local function sum (n, f) local s = 0; for i = 1, n do s = s + f(i) end return s end
  local function main (n)
    local k, s = 2, 0
    for r = 1, n do
      s = s + sum(10, function (i) return i * k + up end)
      s = s + sum(10, function (i) k = k + 0; return i - r end)
      if r % 100 == 0 then up = up + 1; k = k + 1 end
    end
    return s, k
  end
  for i = 1, 3 do print("made", main(500)) end
end
