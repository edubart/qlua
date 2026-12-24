-- tables that grow by string keys ('newfield' in ljit_r_table.c): the nodes have
-- to be where 'rehash' puts them, so 'next' gives the keys in the same order as in
-- a table filled by 'rawset', which does not come there (as long as it is all names)
local x = 7
local function random (n) x = x * 16807 % 2147483647; return x % n + 1 end

local function set (t, k, v) t[k] = v end
local function same (a, b)
  local k, v
  local n = 0
  repeat
    local j, w = next(b, k)
    k, v = next(a, k)
    if k ~= j or v ~= w then return false end
    n = n + 1
  until k == nil
  return n - 1
end

-- the same when names may come in another order: their nodes stay when a list grows
-- ('luaJ_append'), and templates have the keys that most tables get later
local function alike (a, b)
  local n, names, k = 0, 0, nil
  for j, w in next, b do
    if a[j] ~= w then return false end
    n = n + 1
    if type(j) ~= "string" then
      repeat k = next(a, k) until type(k) ~= "string"
      if k ~= j then return false end
    else names = names + 1 end
  end
  for j in next, a do if type(j) == "string" then names = names - 1 end end
  return names == 0 and n
end

local big = 1 << 30
-- 'del', 'int', 'bool': one of so many keys is removed, or no string
local function fill (n, del, int, bool, mt)
  local a, b = setmetatable({}, mt), setmetatable({}, mt)
  local same = int == big and bool == big and same or alike
  local names = {}
  for i = 1, n do
    local k = "k" .. random(100000)
    if random(int) == 1 then k = random(20) end
    if random(bool) == 1 then k = random(2) == 1 end
    if random(del) == 1 and #names > 0 then k = names[random(#names)] end
    local v = i
    if rawget(b, k) ~= nil and random(3) > 1 then v = nil end
    names[#names + 1] = k
    if i % 3 == 0 then set(a, "no" .. i, nil) end  -- (nothing happens)
    set(a, k, v); rawset(b, k, v)
    if #names % 4 == 0 and not same(a, b) then return "differs at", i, k end
  end
  return same(a, b)
end
-- (a collection between the two stores marks a removed key as dead in one table
-- before the other, which moves later keys)
collectgarbage("stop")
local sum = 0
for i = 1, 300 do
  sum = sum + fill(i % 40, big, big, big)
  sum = sum + fill(i % 40, 4, big, big) * 3
  sum = sum + fill(i % 40, 6, 5, big) * 5
  sum = sum + fill(i % 40, 6, 9, 5) * 7
  sum = sum + fill(i % 20, 9, big, big, {})
end
print(sum, fill(3000, big, big, big) > 2000, fill(3000, 5, 9, 9) > 500)
collectgarbage("restart")

-- constants as keys, with a template or without
local function object (i)
  local o = setmetatable({}, {})
  o.a = i; o.b = i; o.c = i
  if i % 2 == 0 then o.d = i end
  if i % 3 == 0 then o.e = i; o.f = i; o.g = i end
  if i % 5 == 0 then o.h = i; o.i = i end
  return o
end
local n = 0
for i = 1, 600 do
  local o, r = object(i), setmetatable({}, {})
  for k in ("abcdefghi"):gmatch(".") do if o[k] then rawset(r, k, i) end end
  n = n + alike(o, r)
end
print(n)

-- '__newindex', from the start and later
local log = 0
local mt = {}
local function make (i)
  local o = setmetatable({}, mt)
  o.a = i; o.b = i; o.c = i; o.d = i; o.e = i
  return (o.a or 0) + (rawget(o, "e") or 0)
end
local s = 0
for i = 1, 600 do
  if i == 400 then mt.__newindex = function (o, k, v) log = log + 1 end end
  s = s + make(i)
end
print(s, log)

-- the collector must see new objects stored in old tables under old keys
collectgarbage("generational")
local keys, old = {}, {}
for i = 1, 8 do keys[i] = "key" .. i end
for i = 1, 100 do old[i] = {} end
for i = 1, 8 do
  collectgarbage(); collectgarbage()  -- the tables are old now
  for j = 1, 100 do set(old[j], keys[i], {i * j}) end
  collectgarbage("step")
  local junk = {}
  for j = 1, 200 do junk[j] = {-j} end
end
local c = 0
for j = 1, 100 do for i = 1, 8 do c = c + old[j][keys[i]][1] end end
print(c)
