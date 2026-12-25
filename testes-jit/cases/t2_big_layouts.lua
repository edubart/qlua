-- fields of tables with more nodes than get a layout number: the region asks
-- for the key at the node that it knows
local function kind (r, x)  -- 18 to 20 fields, their places depend on 'r'
  local t = {}
  for i = 1, 17 + r % 3 do t["f" .. r .. "_" .. i * i] = 1000 + i end
  t.x = x
  return t
end
local function get (l, n)
  local s = 0
  for i = 1, n do s = s + l[i].x end
  return s
end
local function set (l, n)
  for i = 1, n do l[i].x = i end
end
local function both (l, n)
  local s = 0
  for i = 1, n do local t = l[i]; t.x = t.x + 1; s = s + t.x end
  return s
end
local function sum (l)  -- all fields
  local s = 0
  for _, t in ipairs(l) do for _, v in pairs(t) do s = s + v end end
  return s
end
for r = 1, 12 do
  local get, set, both = load(string.dump(get)), load(string.dump(set)),
                         load(string.dump(both))
  local l = {}
  for i = 1, 60 do l[i] = kind(r, i) end
  for i = 1, 4 do get(l, 60); set(l, 60); both(l, 60) end
  for i = 1, 60, 7 do l[i] = kind(r + i, i) end
  print(get(l, 60), both(l, 60))
  set(l, 60)
  print(get(l, 60), sum(l))
end
