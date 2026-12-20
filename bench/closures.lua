-- Closures and upvalues: factory-made counters/accumulators, higher-order
-- map/filter/reduce with anonymous functions, composition, varargs.

local N = tonumber(arg and arg[1]) or 115

local function make_counter(start, step)
  local n = start
  return function()
    n = n + step
    return n
  end
end

local function make_accumulator()
  local total, calls = 0, 0
  local acc = {}
  function acc.add(x)
    total = total + x
    calls = calls + 1
  end
  function acc.get()
    return total, calls
  end
  return acc
end

local function map(t, f)
  local r = {}
  for i = 1, #t do r[i] = f(t[i]) end
  return r
end

local function filter(t, pred)
  local r = {}
  for i = 1, #t do
    local v = t[i]
    if pred(v) then r[#r + 1] = v end
  end
  return r
end

local function reduce(t, f, init)
  local acc = init
  for i = 1, #t do acc = f(acc, t[i]) end
  return acc
end

local function compose(...)
  local fns = { ... }
  local n = select("#", ...)
  return function(x)
    for i = n, 1, -1 do x = fns[i](x) end
    return x
  end
end

local function sum_args(...)
  local s = 0
  for i = 1, select("#", ...) do
    s = s + (select(i, ...))
  end
  return s
end

local function bind(f, a)
  return function(...) return f(a, ...) end
end

local function add(a, b) return a + b end

local function run(size, start)
  local data = {}
  local counter = make_counter(start, 3)
  for i = 1, size do data[i] = counter() % 1000 end

  local acc = make_accumulator()
  local offset = 7
  local squares = map(data, function(x) return x * x % 9973 + offset end)
  local evens = filter(squares, function(x) return x % 2 == 0 end)
  local total = reduce(evens, function(a, b) return a + b end, 0)
  acc.add(total)

  local inc = bind(add, 1)
  local dbl = function(x) return x * 2 end
  local f = compose(inc, dbl, inc)
  local composed = reduce(map(data, f), add, 0)
  acc.add(composed)

  local vsum = 0
  for i = 1, size, 4 do
    vsum = vsum + sum_args(data[i], data[i + 1] or 0, data[i + 2] or 0, i)
  end
  acc.add(vsum)

  -- Many short-lived closures each capturing a fresh upvalue.
  local adders = {}
  for i = 1, 64 do
    adders[i] = function(x) return x + i end
  end
  local s = 0
  for i = 1, size do s = adders[i % 64 + 1](s) % 1000003 end
  acc.add(s)

  -- A fresh counter closure per element, called a few times each.
  local csum = 0
  for i = 1, size, 2 do
    local c = make_counter(data[i], i % 5 + 1)
    c()
    csum = csum + c() + c()
  end
  acc.add(csum % 1000003)

  return acc.get()
end

local check, calls = 0, 0
for iter = 1, N do
  local t, c = run(10000, iter)
  check = (check + t) % 1000000007
  calls = calls + c
end

print(string.format("closures %d %d", check, calls))
