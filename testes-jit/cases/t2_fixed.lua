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
