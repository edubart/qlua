-- Numbers in upvalues of inlined functions, which a loop keeps in registers
-- ('upslot', ljit_r_tr.c): what gives such an upvalue another value.
local seed, scale, count = 42, 3, 0
local function random()
  seed = (seed * 3877 + 29573) % 139968
  return seed / 139968
end
local function add(x) count = count + 1; return x * scale + count end
local function peek() return count end

local function sums(n)
  local s = 0
  for i = 1, n do s = s + random() + add(i) end
  return s
end
for _ = 1, 5 do print(sums(400), seed, count) end

-- two closures with the same upvalue, and with one of another type
local function both(n)
  local s = 0
  for i = 1, n do
    s = s + add(i) + peek()
    if i % 50 == 0 then count = 0.5 elseif i % 77 == 0 then count = 2 end
    s = s + peek()
  end
  return s
end
for _ = 1, 5 do print(both(400), count) end

-- a function that puts another one of the same code in its place while it runs
local counter
local function new(c)
  return function(other)
    c = c + 1
    if other then counter = other end
    return c
  end
end
counter = new(0)
local function swap(n, at, other)
  local s = 0
  for i = 1, n do s = s + counter(i == at and other) end
  return s
end
for k = 1, 6 do print(swap(300, 100 + k, new(k * 1000)), counter()) end
for k = 1, 3 do print(swap(300, 1, new(k)), swap(300, 300, new(-k)), counter()) end
-- in every turn
local a, b, n
local function cross(d)
  return function(i)
    d = d + i
    if i & 1 == 0 then n = a else n = b end
    d = d + 1
    return d
  end
end
a, b = cross(0), cross(1000)
local function turns(m)
  local s = 0
  n = a
  for i = 1, m do s = s + n(i) end
  return s
end
for _ = 1, 6 do print(turns(500), a(1), b(1)) end

-- the same in a local slot, and joined upvalues
local function slots(n, f, g)
  local s = 0
  for i = 1, n do
    s = s + f()
    if i % 100 == 0 then f, g = g, f end
    if i == 250 then debug.upvaluejoin(f, 1, g, 1) end
  end
  return s
end
for k = 1, 4 do print(slots(400, new(k), new(k * 100))) end

-- a number that becomes something else
local v = 1
local function get() return v end
local function put(x) v = x end
local function kinds(n, x)
  local s = 0
  for i = 1, n do
    put(i); s = s + get()
    if i == n - 5 then put(x) end
    s = s + (tonumber(get()) or 0)
  end
  return s
end
for _, x in ipairs { 1, 2.5, "3", false, 7 } do print(kinds(300, x), v) end

-- lists that grow in a loop which keeps such a number
local function fill(n)
  local t = {}
  for i = 1, n do t[#t + 1] = random() * scale end
  return #t, t[n]
end
for _ = 1, 4 do print(fill(500)) end
