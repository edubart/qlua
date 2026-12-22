-- Regions check the layout of a table once (facts, ljit_r_tr.c): what ends it.
local out = {}
local function show (...) out[#out + 1] = table.concat({...}, " ") end

-- a new key takes the node of a key without a value, whose layout was checked
-- (tables of one node): the key is not there any more
local function newkey (ts, us, n)
  local x = 0.0
  for i = 1, n do
    local t, u = ts[i], us[i]
    x = x + t.p
    u.p = nil
    u.q = 1.5
    x = x + t.p * 0.5
  end
  return x
end
do
  local ts, us = {}, {}
  for i = 1, 300 do
    ts[i] = {p = i + 0.5}
    us[i] = i < 300 and {p = 1.0} or ts[i]
  end
  show("newkey", newkey(ts, us, 299), tostring(pcall(newkey, ts, us, 300)))
end

-- a store of another type, by another name of the table and by any key
local function alias (ts, us, vs, n)
  local x, s = 0.0, 0
  for i = 1, n do
    local t, u = ts[i], us[i]
    x = x + t.p
    u.p = vs[i]
    local v = t.p
    if v == "s" then s = s + 1; t.p = 1.0 else x = x + v end
  end
  return x, s
end
local function anykey (ts, ks, vs, n)
  local x, s = 0.0, 0
  for i = 1, n do
    local t = ts[i]
    x = x + t.p
    t[ks[i]] = vs[i]
    x = x + t.p
    t.p = 0.5
  end
  return x
end
do
  local ts, us, vs, ks = {}, {}, {}, {}
  for i = 1, 300 do
    ts[i] = {p = i + 0.25, q = 1.0}
    us[i] = i % 3 == 0 and ts[i] or {p = 1.0, q = 1.0}
    vs[i] = (i > 200 and i % 2 == 0) and "s" or 2.5
    ks[i] = i > 250 and "p" or "q"
  end
  show("alias", alias(ts, us, vs, 300))
  for i = 1, 300 do vs[i] = i > 250 and 7 or 2.5 end
  show("anykey", anykey(ts, ks, vs, 300))
end

-- another table in the slot; paths that meet with and without the check
local function slots (ts, us, n)
  local x = 0.0
  for i = 1, n do
    local t = ts[i]
    x = x + t.p
    t = us[i]
    x = x + t.p
  end
  return x
end
local function meet (ts, n)
  local x, y, z = 0.0, 0.0, 0
  for i = 1, n do
    local t = ts[i]
    if i >= 200 and i % 2 == 1 then
      z = z + 1; y = y + 0.5; z = z + i; y = y * 0.5; z = z - 3
    else x = x + t.p end
    x = x + t.p * 0.5
    x = x + t.q
  end
  return x + y + z
end
do
  local ts, us, ws = {}, {}, {}
  for i = 1, 300 do
    ts[i] = {p = i + 0.5, q = 1.5}
    us[i] = i < 200 and {p = i + 0.5, q = 1.5}
            or {a = 9.5, b = 8.5, c = 7.5, d = 6.5, e = 5.5, p = i + 0.5}
    ws[i] = {p = (i < 200 or i % 2 == 0) and 1.5 or 4, q = 0.25}
  end
  show("slots", slots(ts, us, 300))
  show("meet", meet(ws, 300))
end

-- checked before a loop, another table after its first iteration
local function loop (ts, us, n)
  local x = 0.0
  for i = 1, n do
    local t = ts[i]
    x = x + t.p
    for j = 1, 3 do
      x = x + t.p * 0.5
      t = us[i]
    end
  end
  return x
end
do
  local ts, us = {}, {}
  for i = 1, 300 do
    ts[i] = {p = i + 0.5}
    us[i] = i < 200 and {p = 1.5} or {a = 9.5, b = 8.5, c = 7.5, d = 6.5, p = 2.5}
  end
  show("loop", loop(ts, us, 300))
end

-- a bridge that rehashes the table
local function bridge (ts, n, add)
  local x = 0.0
  for i = 1, n do
    local t = ts[i]
    x = x + t.p * 0.5 + t.p * 0.25
    add(t, i)
    x = x + t.p * 0.5 + t.p * 0.25
  end
  return x
end
do
  local ts = {}
  for i = 1, 300 do ts[i] = {p = i + 0.5} end
  show("bridge", bridge(ts, 300, function (t, i)
    if i > 200 then for k = 1, 9 do t["n" .. k] = k + 0.25 end end
  end))
end
print(table.concat(out, "\n"))
