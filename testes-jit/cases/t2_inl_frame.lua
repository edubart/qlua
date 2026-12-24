-- decide: inlined: compiled 73,
-- inlined functions with upvalues that are locals of the running function: in
-- regions these are its slots, which may be in registers

local function deep (n) return n == 0 and 0 or 1 + deep(n - 1) end
local function show (...)
  local t = table.pack(...)
  for i = 1, t.n do
    t[i] = type(t[i]) == "table" and "table" or type(t[i]) == "function" and "function"
           or (tostring(t[i]):gsub("0x%x+", "PTR"))
  end
  return table.concat(t, " ")
end
local none = function () end

-- read, as numbers and tables, and written by the loop itself
local function reads (n, at, change)
  local k, cfg, sum, last = 3, {scale = 2, off = 0.5}, 0, 0
  local function f (x) return x * k + cfg.scale end
  local function g (x) return x + last end
  local function h () cfg.off = cfg.off + 1; return cfg.off end
  local function get (name) return cfg[name] end
  for i = 1, n do
    sum = sum + f(i) + g(i) + h() + get("scale")
    last = i
    if i % 7 == 0 then k = k + 1 end
    if i == at then change(f, g, h, i) end
    if i % 50 == 0 then cfg = {off = cfg.off, scale = i} end
  end
  return sum, k, last, cfg.off
end
reads(60, 0); reads(60, 0)
print(reads(100, 0, none))
local changes = {
  set = function (f) debug.setupvalue(f, 1, 7) end,
  setflt = function (f) debug.setupvalue(f, 1, 0.25) end,
  settab = function (f) debug.setupvalue(f, 2, {scale = 1.5, off = 3}) end,
  setstr = function (f) debug.setupvalue(f, 1, "5") end,
  bad = function (f) debug.setupvalue(f, 1, {}) end,
  notab = function (f, g, h) debug.setupvalue(h, 1, 12) end,
  joinown = function (f, g) debug.upvaluejoin(f, 1, g, 1) end,          -- another slot
  joinother = function (f) local z = 100; debug.upvaluejoin(f, 1, function () return z end, 1) end,
  joinout = function (f) debug.upvaluejoin(f, 1, deep, 1) end,          -- 'deep' itself
  setlocal = function () debug.setlocal(2, 4, 11) end,                  -- (k)
}
local names = {}
for n in pairs(changes) do names[#names + 1] = n end
table.sort(names)
for _, n in ipairs(names) do
  for _, at in ipairs {1, 30, 77} do
    deep(9); print(n, at, show(pcall(reads, 100, at, changes[n])))
  end
end

-- functions that set such a local; two that share one
do
  local function run (n)
    local c, d, s = 0, 0.5, 0
    local function inc () c = c + 1 end
    local function add (x) d = d + x; return d end
    local function cur () return c end
    for i = 1, n do inc(); s = s + cur() + add(i); c = c + 1 end
    return c, d, s
  end
  print(run(100)); print(run(100))
end

-- closures of the same code from another call of the function
do
  local other
  local function run (n, keep, use)
    local k = n
    local function f (x) return x + k end
    if keep then other = f end
    if use then f = other end
    local s = 0
    for i = 1, 100 do
      s = s + f(i)
      if i == 60 and use == 2 then f = function (x) return -x end end
    end
    return s
  end
  print(run(1, true), run(2), run(3, false, 1), run(4), run(5, false, 2), run(6))
  local function rec (n)
    local k = n
    local function f (x) return x * k end
    local s = 0
    for i = 1, 40 do s = s + f(i); if i == 20 and n > 0 then s = s + rec(n - 1) end end
    return s
  end
  print(rec(4), rec(4))
  local co = coroutine.wrap(function ()
    local k = 5
    other = function (x) return x + k end
    for i = 1, 3 do k = k + coroutine.yield(k) end
    return k
  end)
  co()
  print(run(3, false, 1), co(10), run(3, false, 1), co(0.5), run(3, false, 1))
end

-- metamethods, tail calls, 'ipairs', a local in an inner block
do
  local get, hits = {a = function (o) return o._a end}, 0
  local mt = {__index = function (o, k) local g = get[k]; if g then return g(o) end return nil end,
              __newindex = function (o, k, v) hits = v; rawset(o, "_" .. k, v) end}
  local o, s, list = setmetatable({_a = 1}, mt), 0, {1, 2.5, 3}
  local step = 2
  local add = function (x) return x + step end
  local twice = function (x) return add(add(x)) end
  for i = 1, 100 do
    s = s + o.a + twice(i)
    if i == 70 then get = {a = function () return 100 end} end
    if i == 80 then step = 0.5 end
    if i % 40 == 0 then o.a = i; o._a = i end
  end
  print(s, hits, o._a)
  for j = 1, 30 do
    local w = j
    local f = function (x) return x * w end
    for i, v in ipairs(list) do s = s + f(v) + f(i) end
    w = w + 1
    for i = 1, 5 do s = s - f(i) end
  end
  print(s)
end

-- errors name the upvalue, and hooks and yields see the locals
do
  local function run (n, at, what)
    local k, t = 1, {v = 1}
    local function f (x) return x + k end
    local function g () return t.v + 1 end
    local s = 0
    for i = 1, n do
      if i == at then if what == 1 then k = nil elseif what == 2 then t = nil elseif what == 3 then t.v = {} end end
      s = s + f(i) + g()
      if i == at and what == 4 then k = coroutine.yield(s) end
    end
    return s
  end
  run(100, 0); run(100, 0)
  for w = 1, 3 do deep(9); print((select(2, xpcall(run, debug.traceback, 100, 60, w)):gsub("%s+%[C%].*", ""))) end
  local co = coroutine.wrap(run)
  print(co(100, 50, 4), co(2.5))
  local ev = {}
  debug.sethook(function ()
    local _, v = debug.getlocal(2, 4)
    ev[#ev + 1] = show(v)
  end, "l")
  run(4, 0); debug.sethook()
  print(#ev, table.concat(ev, " "))
end
