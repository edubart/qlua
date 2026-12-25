-- a field or item that was just loaded or stored is not loaded again ('values'
-- in ljit_r_tr.c), but for a store to that name by another table, a call that
-- may change it, a metamethod, or a way that did not load it
local o = {}
for i = 1, 8 do o[i] = {x = i, y = 0.5, i, 2.5, n = {v = i}} end
local up = o[1]
local function bump (e) e.x = e.x + 1; return e.x end
local function other (e, f)
  if e.x > 40 then e.x, f.n = 0, {v = f.x} end
end
local function run (m, f)
  local s, big = 0, 0
  for i = 1, m do
    local e = o[i % 8 + 1]
    e.x = e.x + e[2]; s = s + e.x          -- the value stored
    f.x = 3; s = s + e.x                    -- (by another name)
    e[1] = i; e[2] = 2.5; s = s + e[1] + e[2]
    f[1] = 7; s = s + e[1]
    if e.y > big then big = e.y end
    if i % 3 == 0 then s = s + e.n.v else f.n.v = i end
    s = s + e.n.v * e.n.v                    -- (known on one way only)
    s = s + bump(e) + e.x + up.x + up.x
    if i % 7 == 0 then other(e, f) end
    s = s + e.x + e.n.v
  end
  return s, big
end
for k = 1, 30 do
  local s, big = run(20, o[k % 8 + 1])
  if k % 6 == 0 then print(k, s, big) end
end
-- changed on one way only
local function oneway (m, f)
  local s = 0
  for i = 1, m do
    local e = o[i % 2 + 1]
    local x = e.x
    if i % 4 == 1 then f.x = i else s = s + 1 end
    s = s + x; s = s + e.x * 3
  end
  return s
end
for k = 1, 5 do print(oneway(41, o[2])) end
-- a metamethod gives another value each time
local n = 0
local function count (t, k) n = n + 1; return n end
local function twice (t, m) local s = 0
  for i = 1, m do s = s + t.z * 10 + t.z + t[5] * 10 + t[5]; if i == 30 then t.z = i end end
  return s
end
print(twice({z = 1, 2, 3, 4, 5, 6}, 40))
print(twice(setmetatable({}, {__index = count, __newindex = count}), 40), n)
for k = 1, 3 do print(twice(setmetatable({z = 2}, {__index = count}), 40), n) end
-- a call changes it, while the old value is still used
local list = {1, 2, 3}
local tab = {x = 1}
local function store (t, i) rawset(t, "x", i % 5) end
local function change (m)
  local s = 0
  for i = 1, m do
    local a = list[1]; table.insert(list, 1, i); s = s + a; s = s + list[1] * 5
    table.remove(list)
    local t = tab
    local b = t.x; store(t, i); s = s + b; s = s + t.x * 3
    local c = t.x; rawset(t, "x", i); s = s + c; s = s + t.x * 3
  end
  return s
end
for k = 1, 5 do print(change(41)) end
