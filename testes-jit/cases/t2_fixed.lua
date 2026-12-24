-- Values that stay the same in a loop, numbers and tables from fields and items,
-- are loaded once and kept, until a store may change them.  Each function has
-- one thing that changes one, or seems to.
local out = {}
local function P (...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = tostring(t[i]) end
  out[#out + 1] = table.concat(t, " ")
end
local C = {base = 3, tab = {5, 6, 7}}; C.__index = C
local D = {base = 4.5, tab = {1, 2, 3}}; D.__index = D
function C.at (o, i) return o.r[i] end
function C.sum (o, i) return o.r[i] * o.f + o.sub.r[i + 1] end
function C.setf (o, v) o.f = v end
function C.add (o, v) o.f = o.f + v; o.n = o.n + 1 end
local function row (k) local t = {}; for i = 1, 8 do t[i] = i * k + 0.5 end return t end
local function obj (k)
  return setmetatable({f = k + 0.25, n = k, r = row(k), q = row(k + 1), m = {row(1), row(2)}, sub = {r = row(-k), n = 1}}, C)
end
local F = {}

function F.names (o, p, n)  -- another name; the same one in another table
  local s = 0
  for i = 1, n do s = s * 0.5 + o.f + o.n; o.x = i; if i % 3 == 0 then p.f = i + 0.5 end end
  return s
end
function F.kinds (o, p, n)  -- it becomes a number of the other type
  local s = 0
  for i = 1, n do s = s * 0.5 + o.f + o.n; if i % 4 == 0 then o.n = i * 0.5 elseif i % 4 == 2 then o.n = i end end
  return s, o.n
end
function F.method (o, p, n)  -- in functions that are inlined
  local s = 0
  for i = 1, n do s = s * 0.5 + o:at(3) + o:sum(2); if i % 5 == 0 then p:setf(i * 0.25) end end
  return s
end
function F.items (o, p, n)  -- numbers in the array, tables in the other
  local s, r, q = 0, o.r, p.r
  for i = 1, n do s = s * 0.5 + r[3] + o.m[2][4]; q[i % 8 + 1] = s end
  return s
end
function F.rows (o, p, n)  -- a row is replaced
  local s, m = 0, p.m
  for i = 1, n do s = s * 0.5 + o.m[2][4]; m[i % 2 + 1] = i % 3 == 0 and o.r or o.q end
  return s
end
function F.lost (o, p, n)  -- a row becomes a number
  local s, m = 0, p.m
  for i = 1, n do s = s * 0.5 + o.m[2][4]; if n > 20 and i == 9 then m[2] = 1.5 end end
  return s
end
function F.copy (o, p, n)  -- the variable that got it changes, not the field
  local s, x = 0, 0
  for i = 1, n do x = o.n; s = s * 0.5 + x; x = x + i; s = s + o.n * x end
  return s, x
end
function F.last (o, p, n)  -- the variable is used after the loop, or a break
  local s, x, t = 0, 0
  for i = 1, n do x = o.f; t = o.sub; s = s + x; if s > 90 then break end; s = s + 1 end
  return s, x, t.n
end
function F.key (o, p, n)  -- the key changes
  local s, j = 0, 1
  for i = 1, n do s = s * 0.5 + o.r[j] + o.r[j + 1]; if i % 4 == 0 then j = j % 5 + 1 end end
  return s
end
function F.vars (o, p, n)  -- the table's variable changes
  local s = 0
  for i = 1, n do s = s * 0.5 + o.f; if i % 4 == 0 then o, p = p, o end end
  return s
end
function F.index (o, p, n)  -- an inherited one, from another table now
  local s = 0
  for i = 1, n do
    s = s * 0.5 + o.base + o.tab[3]
    if i % 4 == 0 then C.__index = i % 8 == 0 and C or D end
  end
  C.__index = C
  return s
end
function F.index2 (o, p, n)  -- the same, only from a variable
  local s, M = 0, {__index = C}
  setmetatable(o, M)
  for i = 1, n do
    local t = o.tab
    s = s * 0.5 + t[i % 3 + 1]
    if i % 4 == 1 then M.__index = D elseif i % 4 == 3 then M.__index = C end
  end
  return s
end
function F.hide (o, p, n)  -- ... or found in the object itself
  local s = 0
  for i = 1, n do s = s * 0.5 + o.base; if i == 7 then p.base = 9 end end
  p.base = nil
  return s
end
function F.again (o, p, n)  -- the loop is left and comes back, past its start
  local s, i = 0, 0
  goto start
  ::out:: o.f = o.f + 1; s = s % 100
  ::start::
  while i < n do
    i = i + 1
    s = s * 0.5 + o.f + o.sub.r[2]
    if i % 7 == 0 then goto out end
  end
  return s
end
local cnt = 0
local function up (o, i) local t = i % 4 < 2 and o or o.other; return t.n + t.sub.n end
function F.frame (o, p, n)  -- a slot of an inlined function has another table
  local s = 0; o.other = p
  for i = 1, n do s = s * 0.5 + up(o, i) + up(p.other or o, i) end
  o.other = nil
  return s
end
function F.lib (o, p, n)  -- functions of the library that store
  local s = 0
  for i = 1, n do
    s = s * 0.5 + o.f + o.r[1]
    if i % 6 == 0 then rawset(p, "f", i) elseif i % 6 == 3 then table.insert(p.r, 1, i); table.remove(p.r) end
  end
  return s
end
-- numbers that the loop stores, too: what is kept gets the new value
function F.sums (o, p, n)
  for i = 1, n do o.f = o.f + i * 0.5; o.n = o.n + i end
  return o.f, o.n
end
function F.sums2 (o, p, n)  -- the same field of another table, or of the same
  for i = 1, n do o.f = o.f + 0.5; p.f = p.f * 0.5 + 1; o.n = o.n + 1; p.n = p.n + 2 end
  return o.f, p.f, o.n, p.n
end
function F.sumst (o, p, n)  -- the same, both through one temporary
  for i = 1, n do o.sub.n = o.sub.n + 1; p.sub.n = p.sub.n + 2 end
  return o.sub.n, p.sub.n
end
function F.sumsm (o, p, n)  -- in functions that are inlined
  for i = 1, n do o:add(i); if i % 3 == 0 then p:add(0.5) end end
  return o.f, o.n, p.f, p.n
end
function F.sumsif (o, p, n)  -- not in every turn; other kinds of values
  for i = 1, n do
    o.f = o.f + 1.5
    if i % 3 == 0 then o.f = 1 elseif i % 7 == 0 then o.f = i end
    if n > 20 and i == 25 then o.f = "7" end
  end
  return o.f
end
function F.sumsold (o, p, n)  -- the old value is still used after the store
  local s, x = 0, 0
  for i = 1, n do x = o.f; o.f = x + 1.5; s = s * 0.5 + x * o.f; o.n = i; s = s + o.n end
  return s, x, o.f
end
function F.sumskey (o, p, n)  -- it is the key of an item
  local s, r = 0, o.r; o.n = 0
  for i = 1, n do o.n = o.n % 8 + 1; s = s * 0.5 + r[o.n] end
  return s
end
function F.sumsnew (o, p, n)  -- inherited at first; gone; then '__newindex'
  local s = 0
  for i = 1, n do
    o.base = o.base + 1; s = s * 0.5 + o.base
    if n > 20 and i == 21 then o.base = nil end
  end
  return s, rawget(o, "base"), C.base
end
function F.sumsvar (o, p, n)  -- the table's variable changes
  for i = 1, n do o.f = o.f + i; if i % 5 == 0 then o, p = p, o end end
  return o.f, p.f
end

do
  local T, U = {n = 1, r = {1, 2.5}}, {n = 2, r = {3, 4.5}}
  local function inc () U.n = U.n + 2; U.r[2] = U.r[2] + 1 end
  function F.sumsup (o, p, n)  -- upvalues with the same number, other tables
    T.n = 1; U.n = 2; U.r[2] = 4.5
    for i = 1, n do T.n = T.n + 1; inc(); T.r[1] = T.r[1] % 9 + T.n end
    return T.n, U.n, T.r[1], U.r[2]
  end
end
function F.itemst (o, p, n)  -- the same for items: fixed keys, constant or not
  local r, q, j = o.r, p.r, 3
  for i = 1, n do
    r[2] = r[2] + 1.5; r[j] = r[j] * 0.5 + r[2]
    if i % 5 == 0 then q[2] = q[2] - 1 elseif i % 7 == 0 then q[j] = i end
  end
  return r[2], r[3], q[2], q[3]
end
function F.itemsm (o, p, n)  -- a sum in a matrix; another item may be the same
  local m, q, j = o.m, p.m, 4
  for i = 1, n do
    m[2][j] = m[2][j] + q[1][i % 8 + 1] * 0.5
    if i % 6 == 0 then q[2][i % 8 + 1] = 1.5 end
  end
  return m[2][4], q[2][4], q[1][4]
end
function F.itemsk (o, p, n)  -- the key changes, or is a float; other kinds
  local r, j = o.r, 1
  for i = 1, n do
    r[j] = r[j] + 1.5
    if i % 4 == 0 then j = j % 8 + 1 end
    if i % 9 == 0 then r[j] = i elseif n > 20 and i == 23 then j = 2.0 end
  end
  return r[1], r[2], r[3], r[8], j
end
function F.itemskey (o, p, n)  -- the key of an item is an item
  local r, s = {1, 2, 3, 4}, 0
  for i = 1, n do r[1] = r[1] % 4 + 1; s = s * 0.5 + r[r[1]]; r[r[1]] = r[r[1]] + 1; r[1] = r[1] % 4 end
  return s, r[1], r[2], r[3]
end
function F.crowded (o, p, n)  -- too many numbers for the registers
  local a, b, c, d, e, r = 1, 2, 3, 4, 5, p.r
  for i = 1, n do
    a = a + b ~ i; b = b ~ c; c = c + d; d = d ~ e; e = e + a
    o.n = o.n + a; r[1] = r[1] + e
  end
  return a, b, c, d, e, o.n, r[1]
end

local names = {}
for k in pairs(F) do names[#names + 1] = k end
table.sort(names)
for k = 1, 50 do
  for _, name in ipairs(names) do
    local o = obj(k % 5 + 1)
    local p = k > 25 and k % 2 == 0 and o or obj(2)  -- (often the same object)
    if k > 25 and k % 3 == 0 then p.m = o.m; p.r = o.r; p.sub = o.sub end
    P(name, pcall(F[name], o, p, k > 25 and 30 or 14))
  end
end
print((table.concat(out, "\n"):gsub("t2_fixed.lua:%d+", "")))
