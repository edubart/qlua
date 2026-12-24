-- fields of a table that is an upvalue of an inlined function: the table stays
-- in a register from one call to the next ('uptslot' in ljit_r_tr.c), until
-- the closure's slot or an upvalue changes.

local function make (p)
  return function (x) return p.a * x + p.b - p.c end,
         function (q) p = q end,
         function () return p end
end

-- the same closure several times in a turn, in a loop and a function
local function four (f, x)
  return f(x) + f(x + 1) * f(x + 2) - f(x + 3)
end
local function run (f, n)
  local s = 0
  for i = 1, n do s = s + f(i) - f(i * 2) + four(f, i) end
  return s
end

-- two closures of one function in one slot, by turns
local function swap (f, g, n)
  local s, h = 0, f
  for i = 1, n do
    s = s * 3 + h(i) % 1000 + h(i + 1) % 100
    if i % 3 == 0 then h = (h == f) and g or f end
    s = s % 1000003 + h(i)
  end
  return s
end

-- the upvalue changes between two calls, by an inlined function and not
local function change (f, set, t, u, n)
  local s = 0
  for i = 1, n do
    local a = f(i)
    set(i % 2 == 0 and t or u)
    s = (s * 5 + a * 7 + f(i)) % 1000003
  end
  return s
end

-- the table's fields change, get other types, and new ones make it larger
local function store (f, get, n, v)
  local s = 0
  for i = 1, n do
    local a = f(i)
    get().b = i % 10 == 0 and v or i
    s = s + a + f(i)
    if i == n - 5 then get()["x" .. i] = i end
  end
  return s
end

-- an upvalue that is a local variable of the running function
local function open (n)
  local t = { a = 1, b = 2, c = 3 }
  local function f (x) return t.a * x + t.b end
  local s = 0
  for i = 1, n do
    s = s + f(i)
    if i % 7 == 0 then t = { a = i, b = t.a, c = 0 } end
    s = s + f(i) - f(1)
  end
  return s
end

local A = { a = 2, b = 3, c = 4 }
local B = { c = 0.5, b = 1.5, a = 2.5 }
local C = { z = 1, y = 2, x = 3, a = 7, b = 1, c = 1 }
for _ = 1, 4 do
  local f, set, get = make(A)
  local g = make(B)
  print(run(f, 90), run(g, 90), swap(f, g, 100), swap(g, f, 101))
  print(change(f, set, A, C, 100), change(f, set, B, C, 100))
  print(change(f, set, A, setmetatable({ a = 1, b = 1 },
        { __index = function (_, k) return #k end }), 60))
  set{ a = 1, b = 2, c = 3 }
  print(store(f, get, 80, 5), store(f, get, 80, 2.5))
  print(open(100))
end

-- the upvalue is no table any more
local f, set = make(A)
for _ = 1, 3 do run(f, 100) end
set(nil)
print(pcall(run, f, 100))
set("abc")
print(pcall(run, f, 100))
set(A)
print(run(f, 100))

-- more closures and upvalues than are remembered
local function many (n, ...)
  local f1, f2, f3, f4, f5, f6 = ...
  local s = 0
  for i = 1, n do
    s = s + f1(i) + f2(i) + f3(i) + f4(i) + f5(i) + f6(i) + f1(1) + f6(1) + f3(1)
  end
  return s
end
local fs = {}
for i = 1, 6 do fs[i] = make{ a = i, b = i / 2, c = i * 3 } end
for _ = 1, 3 do print(many(100, table.unpack(fs))) end

-- stores to such a table, also from a table of another kind each time
local function counter (p)
  return function (x) p.n = p.n + x; return p.n end,
         function (x) p.last = x; p.n = p.n * 0.5 end,
         function (q) p = q end
end
local function count (add, half, set, t, u, n)
  local s = 0
  for i = 1, n do
    s = s + add(i) + add(1)
    if i % 16 == 0 then half(i % 32 == 0 and i or tostring(i)) end
    if set and i % 25 == 0 then set(i % 50 == 0 and t or u) end
  end
  return s
end
local T, U = { n = 0, last = false }, { last = 1, m = 1, n = 100 }
local R = setmetatable({ n = 5 }, { __newindex = function (t, k, v)
  rawset(t, k, v); io.write(k, "=", tostring(v), " ") end })
for _ = 1, 4 do
  local add, half, set = counter(T)
  print(count(add, half, nil, T, U, 100), T.n, T.last)
  print(count(add, half, set, T, U, 100), T.n, T.last, U.n, U.last)
  set(R); R.last = nil
  print(count(add, half, set, R, U, 100), R.n, R.last, U.n, U.last)
  T.n = 0; U.n = 1 << 40; R.n = 2.5
end
