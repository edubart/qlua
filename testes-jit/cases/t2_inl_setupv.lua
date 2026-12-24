-- decide: compiled 32, rejected 0; entries 1044; deopts 9;
-- tier 2: inlined functions that assign to an upvalue: numbers from registers,
-- any value from its slot, with the barrier when the closure is old, the same
-- variable seen by the loop and by two functions, and an upvalue joined to a
-- slot of the loop's own frame (points t2.upv.alias, t2.upv.cframe,
-- t2.upv.cbarrier).
local dbg = debug

local seed, g, last, tab = 42, 0.5, nil, {}
local function rnd() seed = (seed * 1103515245 + 12345) & 0x7fffffff return seed end
local function fr() g = g * 0.75 + 0.5 return g end
local function keep(v) last = v end
local function peek() return last end

local function numbers(n)
  local s, t = 0, 0.0
  for i = 1, n do s = s + (rnd() & 7); t = t + fr() end
  return s, t
end
print("numbers", numbers(300)); print(seed, g)

local function both(n)  -- the loop reads what the function sets
  local s = 0
  for i = 1, n do rnd(); s = s ~ seed; seed = seed + 1; s = s + (rnd() & 1) end
  return s, seed
end
print("both", both(300))

local function any(n)
  local c = {0, 0, 0, 0, 0}
  for i = 1, n do
    local k = i % 5
    local v
    if k == 0 then v = i elseif k == 1 then v = i + 0.5 elseif k == 2 then v = "s"
    elseif k == 3 then v = tab end
    keep(v)
    if peek() == v then c[k + 1] = c[k + 1] + 1 end
  end
  return table.concat(c, " ")
end
print("any", any(300), last == nil)

-- a white object in a closed, black upvalue: the barrier keeps it
local function mk()
  local held
  return function(v) held = v end, function() return held end
end
for _, mode in ipairs {"incremental", "generational"} do
  collectgarbage(mode)
  local put, get = mk()
  local bad = 0
  for r = 1, 40 do
    collectgarbage(); collectgarbage("step", 1)
    local function fill(n) for i = 1, n do local t = {i}; put(t) end end
    fill(20)
    local junk = {}
    for i = 1, 200 do junk[i] = {i} end
    collectgarbage("step", 1); collectgarbage("step", 100)
    for i = 1, 200 do junk[i] = {-i} end
    if get()[1] ~= 20 then bad = bad + 1 end
  end
  print(mode, bad)
end
collectgarbage("incremental")

-- the upvalue is a slot of the loop's frame from iteration 'at' on
local X, Y = 0, 0
local function setx(v) X = v end
local function sety(v) Y = v end
local function alias(n, at, f, up)
  local x, s = 1, 0
  local function cap() return x end
  for i = 1, n do
    if i == at then dbg.upvaluejoin(f, up, cap, 1) end
    f(i + 0.5)
    s = s + x
    x = x + 1
  end
  return s, x
end
print("alias", alias(100, 0, setx, 1)); print(alias(100, 60, setx, 1), X)
local function aliasm(n, at)
  local x, s = "a", 0
  local function cap() return x end
  for i = 1, n do
    if i == at then dbg.upvaluejoin(sety, 1, cap, 1) end
    sety(i % 2 == 0 and "b" or tab)
    if x == "b" then s = s + 1 end
    x = "a"
  end
  return s, x
end
print("aliasm", aliasm(100, 0)); print(aliasm(100, 60), Y == "b")

-- in a coroutine: open upvalues in another stack, and one that is closed by a
-- coroutine that ends
local function other(n)
  local v = 0
  local function add(i) v = v + i return v end
  local co = coroutine.wrap(function(m)
    local s = 0
    for i = 1, m do s = s + add(i) end
    coroutine.yield(s)
    for i = 1, m do s = s + add(1) end
    return s
  end)
  return co(n), v, co(), v
end
print("other", other(200))

-- an error inside, with the state as it should be
local function boom(v) seed = v; return v + 1 end
local function run(n) local s = 0 for i = 1, n do s = s + boom(i < n and i or {}) end return s end
print(pcall(run, 200)); print(type(seed))

-- a value from memory, stored in a variable of the loop that is in a register
local function aliasv(n, at, vals)
  local x, s = 1, 0
  local function cap() return x end
  for i = 1, n do
    if i == at then dbg.upvaluejoin(sety, 1, cap, 1) end
    sety(vals[i & 1])
    s = s + x
    x = x + 1
  end
  return s
end
print("aliasv", aliasv(200, 0, {[0] = "4", "5"}))
print(aliasv(200, 100, {[0] = "4", "5"}))
