--@ other small=30
-- Functional-style Lua: variadic functions (select('#', ...), {...},
-- unpack), higher-order helpers (map, filter, reduce, compose, curry),
-- iterators written as closures (stateful) and as generic-for triples
-- (stateless), pcall/error with error objects, and string keys built at
-- run time for memoization.

local N = tonumber(arg and arg[1]) or 4200

local unpack = table.unpack or unpack
local select, format = select, string.format

---------------------------------------------------------------- varargs

local function pack(...)
  return { n = select("#", ...), ... }
end

local function sum(...)
  local s = 0
  for i = 1, select("#", ...) do
    s = s + (select(i, ...) or 0)
  end
  return s
end

local function count_nils(...)
  local t = pack(...)
  local c = 0
  for i = 1, t.n do
    if t[i] == nil then c = c + 1 end
  end
  return c
end

local function bind(f, ...)
  local bound = pack(...)
  return function(...)
    local args = { unpack(bound, 1, bound.n) }
    local extra = pack(...)
    for i = 1, extra.n do args[bound.n + i] = extra[i] end
    return f(unpack(args, 1, bound.n + extra.n))
  end
end

local function compose(...)
  local fns = { ... }
  return function(...)
    local results = pack(...)
    for i = #fns, 1, -1 do
      results = pack(fns[i](unpack(results, 1, results.n)))
    end
    return unpack(results, 1, results.n)
  end
end

---------------------------------------------------------------- lists

local function map(f, t)
  local r = {}
  for i = 1, #t do r[i] = f(t[i]) end
  return r
end

local function filter(p, t)
  local r = {}
  for i = 1, #t do
    if p(t[i]) then r[#r + 1] = t[i] end
  end
  return r
end

local function reduce(f, acc, t)
  for i = 1, #t do acc = f(acc, t[i]) end
  return acc
end

local function curry2(f)
  return function(a) return function(b) return f(a, b) end end
end

---------------------------------------------------------------- iterators

-- Stateful: a closure that keeps its own position.
local function range(from, to, step)
  step = step or 1
  local i = from - step
  return function()
    i = i + step
    if i <= to then return i end
  end
end

-- Stateless: the generic-for passes state and control variable back in.
local function evens_step(t, i)
  i = i + 2
  local v = t[i]
  if v ~= nil then return i, v end
end
local function evens(t)
  return evens_step, t, 0
end

-- A closure iterator over the words of a string, built on string.find.
local function words(s)
  local pos = 1
  return function()
    local a, b = s:find("%S+", pos)
    if a then
      pos = b + 1
      return s:sub(a, b)
    end
  end
end

---------------------------------------------------------------- errors

local ValidationError = {}
ValidationError.__index = ValidationError
ValidationError.__tostring = function(e) return "ValidationError: " .. e.msg end

local function validate(x)
  if x % 7 == 0 then
    error(setmetatable({ msg = "multiple of seven", value = x }, ValidationError))
  elseif x % 11 == 0 then
    error("plain string error for " .. format("%d", x), 0)
  end
  return x * 2
end

local function safe_validate(x)
  local ok, res = pcall(validate, x)
  if ok then return "ok", res end
  if getmetatable(res) == ValidationError then return "validation", res.value end
  return "other", #res
end

---------------------------------------------------------------- memoization

local function memoize(f)
  local cache = {}
  return function(...)
    local key = table.concat(map(function(v) return format("%d", v) end, { ... }), ":")
    local v = cache[key]
    if v == nil then
      v = f(...)
      cache[key] = v
    end
    return v
  end
end

local paths
paths = memoize(function(r, c)
  if r == 0 or c == 0 then return 1 end
  return (paths(r - 1, c) + paths(r, c - 1)) % 1000000007
end)

---------------------------------------------------------------- self-test

do
  if sum(1, 2, nil, 4) ~= 7 or select("#", nil, nil) ~= 2 then error("varargs") end
  if count_nils(1, nil, 3, nil, nil) ~= 3 then error("count_nils") end
  local add3 = bind(function(a, b, c) return a + b + c end, 1, 2)
  if add3(3) ~= 6 then error("bind") end
  local f = compose(function(x) return x + 1 end, function(x, y) return x * y end)
  if f(3, 4) ~= 13 then error("compose") end
  local s = 0
  for i, v in evens({ 10, 20, 30, 40, 50 }) do s = s + i * v end
  if s ~= 2 * 20 + 4 * 40 then error("evens") end
  if paths(2, 2) ~= 6 then error("paths") end
  local kind, v = safe_validate(14)
  if kind ~= "validation" or v ~= 14 then error("validate") end
end

---------------------------------------------------------------- workload

local text = "alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu"
local add = curry2(function(a, b) return a + b end)
local add10 = add(10)
local square_then_add = compose(add10, function(x) return x * x end)

local checksum = 0
local kinds = { ok = 0, validation = 0, other = 0 }
for round = 1, N do
  local list = {}
  for i in range(1, 200) do list[#list + 1] = (i * round) % 97 end

  local squares = map(square_then_add, list)
  local odd = filter(function(x) return x % 2 == 1 end, squares)
  local total = reduce(function(a, b) return a + b end, 0, odd)

  local ev = 0
  for i, v in evens(squares) do ev = ev + v % (i + 1) end

  local packed = pack(unpack(list, 1, 50))
  local vs = sum(unpack(packed, 1, packed.n)) + count_nils(nil, round, nil)

  local add_round = bind(sum, round, round)
  local bs = 0
  for i in range(1, 100, 3) do bs = bs + add_round(i, nil, i) end

  local wlen = 0
  for w in words(text) do wlen = wlen + #w * round % 13 end

  for i in range(round, round + 60) do
    local kind, v = safe_validate(i)
    kinds[kind] = kinds[kind] + 1
    checksum = (checksum + v) % 1000000007
  end

  local p = paths(round % 40 + 5, round % 30 + 5)

  checksum = (checksum * 31 + total + ev + vs + bs + wlen + p) % 1000000007
end

print(format("funcs ok=%d validation=%d other=%d checksum=%d",
  kinds.ok, kinds.validation, kinds.other, checksum))
