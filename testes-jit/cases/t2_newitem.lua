-- a region goes on after a store of a new key that C did: integers (while it knows
-- the places of fields), names, other values; and what must leave it
local function order (t)  -- as 'next' goes; sorted if there are names (their hash has a seed)
  local s, names = {}, false
  for k in next, t do s[#s + 1] = tostring(k); names = names or type(k) == "string" end
  if names then table.sort(s) end
  return table.concat(s, " ")
end
local function sum (t)
  local s = 0
  for k, v in next, t do
    s = s + (tonumber(v) or 1) + (type(k) == "number" and k * 3 or type(k) == "string" and #k or 0)
  end
  return s
end

-- marks by number, with holes; numbers past 2^31 and below 0; 'q.head' stays known
local function marks (seen, q, n, step)
  local s = 0
  for i = 1, n do
    s = s + q.head
    seen[i * step] = true
    s = s + q.head * 2; q.head = q.head + 1
    if seen[i * step + step] then s = s + 1000 end
  end
  return s
end
for r = 1, 60 do marks({}, {head = 1}, 20, 7) end
for _, step in ipairs{7, 1, 2, -3, 1 << 31, (1 << 40) + 1, math.maxinteger // 40} do
  local t = {}
  print(marks(t, {head = 1}, 40, step), order(t), sum(t) % 1000003)
end

-- the same table has fields and numbers: no node of a name may move (many names, as
-- only some meet the numbers)
local bad = 0
for i = 1, 200 do
  local a, b, c = "f" .. i, "g" .. i * 3, "h" .. i * 7
  local f = load(((
  "return function (o, n) local s = 0 for j = 1, n do s = s + o.A + o.B + o.C; " ..
  "o[j * 11] = true; s = s + o.C * 3 + o.B * 5 + o.A * 7 end return s end"
  ):gsub("%f[%w][ABC]%f[%W]", {A = a, B = b, C = c})))()
  local function new ()
    local t = {}
    for k = 1, i % 13 do t["x" .. k + i] = k end
    t[a], t[b], t[c] = 1, 2, 3
    return t
  end
  for r = 1, 12 do if f(new(), 9) ~= 9 * (6 + 9 + 10 + 7) then bad = bad + 1 end end
end
print(bad)

-- names and other keys: words counted, objects marked
local function count (words, c)
  local n = 0
  for i = 1, #words do
    local w = words[i]
    local k = c[w]
    if k then c[w] = k + 1 else c[w] = 1; n = n + 1 end
  end
  return n
end
local words, objs = {}, {}
for i = 1, 400 do words[i] = "w" .. (i * i % 97) .. ("y"):rep(i % 3 * 30) end
for i = 1, 60 do objs[i] = {} end
for r = 1, 30 do
  local c = {}
  local n = count(words, c)
  if r % 10 == 0 then print(n, sum(c)) end
  c = {}
  n = count(objs, c) + count(objs, c) + count({true, false, print, true}, c)
  if r % 10 == 0 then print(n, sum(c), c[true], c[false], c[objs[7]]) end
end
local small = 0
for r = 1, 400 do   -- small tables that double
  local c = {}
  small = small + count({"a" .. r % 5, "b", "c" .. r % 3, "d", "e", "b"}, c) + c.b
end
print(small)

-- keys that raise an error or are other numbers, values that are nil
local function store (t, ks, vs, n)
  local s = 0
  for i = 1, n do t[ks[i]] = vs[i]; s = s + 1 end
  return s
end
local ks, vs = {}, {}
for i = 1, 50 do ks[i] = i % 2 == 0 and "k" .. i or i * 10; vs[i] = i end
for r = 1, 60 do store({}, ks, vs, 50) end
for _, b in ipairs{0 / 0, 2.0, 2.5, "n", 77} do
  local k2, v2 = table.move(ks, 1, 50, 1, {}), table.move(vs, 1, 50, 1, {})
  k2[30] = b; v2[40] = nil; v2[41] = nil
  local t = {}
  local ok, e = pcall(store, t, k2, v2, 50)
  print(ok, ok and e or e:gsub("^.-:%d+: ", ""), sum(t), order(t))
end
local k3 = table.move(ks, 1, 50, 1, {}); k3[30] = nil
local ok, e = pcall(store, {}, k3, vs, 50); print(ok, (e:gsub("^.-:%d+: ", "")))
print(pcall(store, 5, ks, vs, 50) == false)

-- a '__newindex' that comes late, for each kind of key
for _, kind in ipairs{"n", "s", "o"} do
  local ks = {}
  for i = 1, 60 do ks[i] = kind == "n" and i * 9 or kind == "s" and "s" .. i or objs[i] end
  local mt = {}
  local function late (t, n, at)
    for i = 1, n do
      t[ks[i]] = i
      if i == at then mt.__newindex = function (t, k, v) rawset(t, k, v * 1000) end end
    end
  end
  for r = 1, 50 do late(setmetatable({}, mt), 60, 0) end
  local t = setmetatable({}, mt)
  late(t, 60, 31)
  local s = 0
  for k, v in next, t do s = s + v end
  print(kind, s)
end

-- numbers that go to the hash part, then an item of the same table read again
local function sparse (t, n, step)
  local s = 0
  for i = 1, n do
    local k = i * step
    t[k] = i * 0.5
    s = s + t[k] + (t[k + 1] or 0.25)
  end
  return s
end
for r = 1, 60 do sparse({}, 30, 1); sparse({}, 30, 3) end
for _, step in ipairs{1, 2, 3, 50} do
  local t = {1.5, 2.5, 3.5}
  print(sparse(t, 60, step), order(t), sum(t))
end

local full0 = {}
for i = 1, 64 do full0[i] = 0.5 end
-- no free node: counting the items of 'a' again would move them to the hash part
local function few (a, n)
  local s = 0
  for i = 1, n do
    a[i] = i * 0.5
    a[i * 1000] = true
    s = s + a[i]; a[i] = nil
  end
  return s
end
for r = 1, 40 do
  local a = table.move(full0, 1, 64, 1, {})
  for i = 1, 64 do a[i] = nil end
  local s = few(a, 60)
  if r % 20 == 0 then print(s, sum(a)) end
end

-- an array that gets smaller when its table is counted again
local function shrink (a, n)
  local s = 0
  for i = 1, n do
    s = s + (a[i] or 0)
    a[i] = nil
    a["z" .. i % 40] = i
    s = s + (a[i + 1] or 0)
  end
  return s
end
for r = 1, 40 do
  local a = {}
  for i = 1, 64 do a[i] = i end
  local s = shrink(a, 64)
  if r % 20 == 0 then print(s, sum(a)) end
end

-- a new name takes the node of a name whose place is known; items seen in the array
-- part, and then new ones in free nodes of the hash part
bad = 0
for i = 1, 60 do
  local a, b, c = "f" .. i, "g" .. i * 3, "h" .. i * 7
  local f = load((([=[
  return function (o, ks, n)
    local s = 0
    for j = 1, n do
      s = s + o.A + o.B
      o[ks[j]] = j
      s = s + o.B * 3 + o.A * 5
    end
    return s
  end]=]):gsub("%u", {A = a, B = b})))()
  local function new (n)
    local t = {[a] = 1, [b] = 2, c = 3, d = 4, e = 5}
    for k = 1, n do t["x" .. k + i] = k end
    return t
  end
  local k1, k2 = {}, {}
  for j = 1, 6 do k1[j] = j * 11; k2[j] = c .. j end
  for r = 1, 40 do f(new(r % 4), k1, 6) end
  for n = 0, 7 do
    if f(new(n), k1, 6) ~= 84 or f(new(n), k2, 6) ~= 84 then bad = bad + 1 end
  end
end
print(bad)
local function put (t, u, from, n)
  local s = 0.5
  for i = from, from + n do
    local x = i * 0.5
    t[i] = x
    s = s + #u; s = s + t[i]; t[i] = s
  end
  return s
end
local full, u = {}, {}
for i = 1, 40 do full[i] = 0.5; u[i] = 0.5 end
for r = 1, 60 do put(full, u, 1 + r % 20, 6) end
for from = 3, 30, 3 do
  local t = {}
  for k = 1000, 1008 do t[k] = 1 end
  print(put(t, u, from, 6), sum(t))
end

-- keys that are strings of a C buffer ('string.rep', above 1 KB: external ones)
local big = {}
for i = 1, 30 do big[i] = i % 3 == 0 and "b" .. i or ("k"):rep(1500 + i % 20) end
local function put (t, ks, n)
  for i = 1, n do t[ks[i]] = i end
  return t
end
for r = 1, 60 do
  local t = put({}, big, 30)
  if r % 20 == 0 then print(t.b3, t[big[1]], t[("k"):rep(1500)], t[("k"):rep(1519)]) end
end
-- an integer at the place of a field without a value, whose name a collection has
-- made dead: the loop still knows the layout of these objects
bad = 0
for i = 1, 15 do
  local a, b, c = "f" .. i, "g" .. i * 3, "h" .. i * 7
  local src = ([[
    local function new () return {A = 1, B = 2, C = 3} end
    local function f (ts, k)
      local s = 0
      for j = 1, #ts do
        local o = ts[j]
        s = s + o.A
        o[k + j] = 1000
        s = s + (o.B or 7) + (o.C or 5)
      end
      return s
    end
    return new, f]]):gsub("%f[%w][ABC]%f[%W]", {A = a, B = b, C = c})
  local new, f = load(src)()
  local function objs ()
    local ts = {}
    for j = 1, 8 do ts[j] = new() end
    return ts
  end
  for r = 1, 30 do f(objs(), 100) end
  for k = 100, 103 do
    local ts = objs()
    for j = 1, 8 do ts[j][b] = nil end
    collectgarbage()
    if f(ts, k) ~= 8 * (1 + 7 + 3) then bad = bad + 1 end
  end
end
print(bad)

-- nil for keys that are there at times
local function clear (t, ks, d)
  for i = 1, #ks do t[ks[i]] = nil; d[i] = i end
  local n = 0
  for k in pairs(t) do n = n + 1 end
  return n
end
local keys = {}
for i = 1, 40 do keys[i] = i % 4 == 0 and i * 100 or i % 4 == 1 and "n" .. i or i % 4 == 2 and {} or i % 8 == 3 end
for r = 1, 40 do
  local t = {x = 1, y = 2, z = 3}
  if r % 10 == 0 then for i = 1, 40, r // 10 do t[keys[i]] = i end end
  local n = clear(t, keys, {})
  if r % 10 == 0 then print(r, n) end
end
local log = setmetatable({a = 1}, {__newindex = function (t, k, v) print(k, v) end})
for r = 1, 40 do clear(r < 39 and {a = 1} or log, {"n1", 300, true}, {}) end
