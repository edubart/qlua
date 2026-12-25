-- Tables that a loop looks up again in every turn ('o.rows[j][i]' over i) stay
-- in a register from its second turn on, until a store may change one of the
-- places on the way.  Each function has one such store, in all turns or, for
-- those that end in an error, in one that comes late.
local N, out = 12, {}
local function P(...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = tostring(t[i]):gsub("^.-:%d+: ", "") end
  out[#out + 1] = table.concat(t, " ")
end
local function make(d)
  local o = {rows = {}, cols = {}, n = 1, deep = {rows = {}}}
  for j = 1, N + 1 do
    o.rows[j], o.cols[j], o.deep.rows[j] = {}, {}, {}
    for i = 1, N do
      o.rows[j][i], o.cols[j][i], o.deep.rows[j][i] = i + j * 0.5 + d, i * j, i - j * 0.25
    end
  end
  return o
end
local fs, names = {}, {}
local function F(name, f) fs[#fs + 1] = f; names[#names + 1] = name end

F("reads", function (o, j)
  local s = 0.5
  for i = 1, N do s = s + o.rows[j][i] * o.deep.rows[j][i] - o.cols[2][i] end
  return s
end)
F("stores numbers into them", function (o, j)
  local s = 0.5
  for i = 1, N do
    o.rows[j][i] = o.rows[j][i] * 0.5 + o.cols[j][i]
    s = s + o.rows[j][i]
  end
  return s
end)
F("same table by another name", function (o, j)
  local s, r = 0.5, o.rows[j]
  for i = 2, N do r[i] = 1.5; s = s + o.rows[j][i] + o.rows[j][i - 1] end
  return s
end)
F("another row", function (o, j)
  local s = 0.5
  for i = 1, N do s = s + o.rows[j][i]; o.rows[j] = o.rows[i % 3 + 1] end
  return s
end)
F("another row, by another name", function (o, j)
  local s, m = 0.5, o.rows
  for i = 1, N do s = s + o.rows[j][i]; m[i] = m[N + 1 - i] end
  return s
end)
F("another field", function (o, j)
  local s, p = 0.5, o
  for i = 1, N do s = s + o.rows[j][i]; p.rows, p.cols = p.cols, p.rows end
  return s
end)
F("another field, by a key in a variable", function (o, j)
  local s, k = 0.5, "rows"
  for i = 1, N do s = s + o.rows[j][i]; o[k] = i % 2 == 0 and o.cols or o.deep.rows end
  return s
end)
F("a field of the same name elsewhere", function (o, j)
  local s, p = 0.5, o.deep
  for i = 1, N do s = s + o.deep.rows[j][i]; p.rows = i % 2 == 0 and o.cols or o.rows end
  return s
end)
F("another key", function (o, j)
  local s = 0.5
  for i = 1, N do s = s + o.rows[j][i]; j = j % 3 + 1 end
  return s
end)
F("another table", function (o, j)
  local s, p = 0.5, o.deep
  for i = 1, N do s = s + o.rows[j][i]; o, p = p, o end
  return s
end)
F("a number over a row, late", function (o, j, late)
  local s, m, k = 0.5, o.rows, late and j or N + 1
  for i = 1, N do s = s + o.rows[j][i]; if i > 6 then m[k] = 7 end end
  return s
end)
F("a number over a row, by a constant key", function (o, j, late)
  local s, m = 0.5, late and o.rows or o.cols
  for i = 1, N do s = s + o.rows[1][i]; m[1] = 7.5 end
  return s
end)
do
  local U, V = nil, nil
  local function set(t) U = t end
  F("upvalues", function (o, j)
    local s = 0.5
    U, V = o.rows, o.cols
    for i = 1, N do s = s + U[j][i] + V[j][i] end
    return s
  end)
  F("another upvalue", function (o, j)
    local s = 0.5
    U, V = o.rows, o.cols
    for i = 1, N do s = s + U[j][i]; U, V = V, U end
    return s
  end)
  F("another upvalue, by a function", function (o, j)
    local s = 0.5
    U, V = o.rows, o.cols
    for i = 1, N do s = s + U[j][i]; set(i % 2 == 0 and V or o.deep.rows) end
    return s
  end)
end
do
  local function row(o, j, i) return o.rows[j][i] end
  local function renew(o, t) o.rows = t end
  F("in a function", function (o, j)
    local s = 0.5
    for i = 1, N do s = s + row(o, j, i) + row(o.deep, i % 3 + 1, i) end
    return s
  end)
  F("another field, by a function", function (o, j)
    local s = 0.5
    for i = 1, N do s = s + o.rows[j][i]; renew(o, i % 2 == 0 and o.cols or o.deep.rows) end
    return s
  end)
end
do
  local mt = {__index = function (o, k) return o.rows[2][3] end}
  F("in an '__index' function", function (o, j)
    local s = 0.5
    local a, b = setmetatable(o, mt), setmetatable(o.deep, mt)
    for i = 1, N do local p = a; if i % 2 == 0 then p = b end; s = s + p.x end
    return s
  end)
end
F("a jump into the middle", function (o, j)
  local s = 0.5
  for i = 1, N do s = s + (i % 2 == 0 and o.rows or o.cols)[j][i] end
  return s
end)
F("conditions", function (o, j)
  local s = 0.5
  for i = 1, N do
    if i % 3 == 0 then s = s + o.rows[j][i] elseif i % 3 == 1 then s = s - o.rows[j][i] * 2 end
    if i % 4 == 0 then s = s + (i % 8 == 0 and o.cols or o.rows)[j][i] end
  end
  return s
end)
F("many tables", function (o, j)
  local s, d = 0.5, o.deep
  for i = 1, N do
    s = s + o.rows[1][i] * o.rows[2][i] + o.rows[3][i] * o.cols[1][i] + o.cols[2][i] * d.rows[1][i] - d.rows[2][i]
  end
  return s
end)
F("numbers in fields, by a constant and by a kept key", function (o, j)
  local s, d = 0.5, o.deep
  for i = 1, N do s = s + o.n * o.rows[j][3] + d.rows[o.n][o.n]; d.rows[j][i] = s % 7 end
  return s
end)
F("a number that a store by another name changes", function (o, j)
  local s, r, d = 0.5, o.rows[j], o.deep
  for i = 1, N do s = s + o.rows[j][3]; r[i] = i * 1.5 end
  for i = 1, N do s = s + o.n; o.n = o.n % 3 + 1 end
  for i = 1, N do s = s + d.rows[1][2]; d.rows[1][i] = i end
  return s
end)
do
  local U = nil
  F("fields of another upvalue", function (o, j)
    local s = 0.5
    local p, q = {n = 3}, {n = 4}
    U = p
    for i = 1, N do s = s * 0.5 + U.n; if i % 3 == 0 then U = q else U = p end end
    return s
  end)
end
F("the loop again over a goto", function (o, j)
  local s, x, k = 0, 0, 0
  ::again::
  for i = 1, 6 do
    s = s + x
    if i > 3 then s = s - x % 3 end
    x = o.n
    s = s + x
  end
  k = k + 1
  if k < 9 then o.n = k * 7; goto again end
  o.n = 1
  return s + x
end)
F("a table after the loop, and the loop again", function (o, j)
  local s, k = 0, 0
  local x, y = o.rows, o.cols
  ::again::
  repeat
    if s % 5 > 3 then y = x end
    s = s + y[j][2] % 7
    x = o.rows
    s = s + x[j][1] + 1
    k = k + 1
  until k % 5 == 0
  s = s + x[1][1]
  if k < 40 then o.rows = k % 2 == 0 and o.cols or o.deep.rows; goto again end
  return s
end)

for n, f in ipairs(fs) do
  local s = 0
  for r = 1, 260 do s = s + f(make(r % 5), r % 3 + 1) % 1000 end
  P(names[n], string.format("%.10g", s))
  local o = make(1)
  P(pcall(f, o, 2, true))
  for j = 1, 3 do
    local r = o.rows[j]
    P(j, type(r) == "table" and table.concat(r, ",") or r)
  end
  o = make(2); o.rows[2] = setmetatable({}, {__index = function (_, i) return i * 2 end})
  P(pcall(f, o, 2))
  o = make(2); o.rows = nil
  P(pcall(f, o, 2))
end
-- a field found through '__index', which the loop changes, also by its name in
-- a variable or in a function
do
  local A, B = {rows = {{}, {1.5, 1.5}}}, {rows = {{}, {100.5, 100.5}}}
  local function put (t, k, v) t[k] = v end
  local function f (o, M, at, n)
    local s = 0
    for i = 1, n do
      s = s + o.rows[2][i % 2 + 1]
      if i > at then M.__index = B end
    end
    return s
  end
  local function g (o, M, at, n)
    local s = 0
    for i = 1, n do
      s = s + o.rows[2][i % 2 + 1]
      if i > at then put(M, "__index", B) end
    end
    return s
  end
  for k = 1, 40 do
    local M = {__index = A}
    P(f(setmetatable({}, M), M, k * 2, 100))
    M.__index = A
    P(g(setmetatable({}, M), M, k * 2, 100))
  end
end
-- a table that goes to a variable that is there already, whose value before it
-- is still in another one, and one on the way that is used later
do
  local m
  local function get (d, n)
    local s, a = 0.5, d
    for i = 3, n do
      a = d; a[i] = s * 0.5
      a = m[1]; s = s * 0.5 + a[i]
    end
    return s
  end
  local function way (o, n)
    local s, a, b = 0
    for i = 1, n do
      a = o.x; b = a.y; s = s * 0.5 + b[i] + a[i]
      a = o; b = a.x; b = b.y; s = s * 0.5 + b[i]; if a ~= o then s = -1 end
    end
    return s
  end
  local function num (k) local t = {}; for i = 1, 20 do t[i] = i * k end return t end
  for k = 1, 60 do
    m = {num(0.5), num(k + 0.25)}
    local x = num(1.5); x.y = num(-k * 0.5)
    P(get(num(2.5), 14)); P(way({x = x}, 14))
  end
end
print(table.concat(out, "\n"))
-- a store by an inlined function through an upvalue of the same number, but its own;
-- a kept item whose key is stored in the loop
do local A, B = {n = 1}, {n = 5}
local function set(v) A.n = v end
local function run(n) local s = 0 for i = 1, n do s = s + B.n set(i) end return s end
for r = 1, 20 do run(40) end
print(run(40), A.n, B.n)
end
do local function run1(o, a, n) local s = 0 for i = 1, n do s = s + a[o.k]; o.k = o.k % 2 + 1 end return s end
local function run2(o, a, n) local s = 0 for i = 1, n do a[1] = a[1] % 2 + 1; s = s + o[a[1]] end return s end
for r = 1, 30 do run1({k = 1}, {1, 200}, 40) run2({3, 40}, {1}, 40) end
print(run1({k = 1}, {1, 200}, 41), run2({3, 40}, {1}, 41))
end
