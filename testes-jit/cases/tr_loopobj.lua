-- A table made in each turn that a variable takes into the next one ('newhome',
-- 'tohome' in ljit_r_virt.h): it is not created while the loop runs.  With
-- others that have it too, fields that change places, types that change, and
-- loops that are left at any place.
-- (Mutation point t2.home.used)
local V = {}; V.__index = V
local function vec (x, y, z) return setmetatable({x = x, y = y, z = z}, V) end
V.__add = function (a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
V.__sub = function (a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
V.__mul = function (a, k) return vec(a.x * k, a.y * k, a.z * k) end
function V:rot () return vec(self.y, self.z, self.x) end
function V:len2 () return self.x * self.x + self.y * self.y + self.z * self.z end
local function S (v)
  if type(v) ~= "table" then return tostring(v) end
  return ("(%s %s %s%s)"):format(v.x, v.y, v.z, getmetatable(v) == V and "" or " raw")
end
local list = {}
for i = 1, 20 do list[i] = vec(i % 7 * 0.5, i, i % 3 == 0 and i or i * 0.25) end

local T = {}
function T.sum (l, n) local s = vec(0, 0, 0); for i = 1, n do s = s + l[i] * 0.5 end; return s end
function T.ipairs (l, n)
  local s = vec(0, 0, 0)
  for i, v in ipairs(l) do if i ~= n then s = s + (v - l[1]) * 2 end end
  return s
end
function T.int (l, n) local s = vec(1, 2, 3); for i = 1, n do s = s + vec(i, -i, 1) end; return s end
function T.rot (l, n)      -- fields change places
  local s = vec(1, 2.5, 3); for i = 1, n do s = s:rot() end; return s
end
function T.old (l, n)      -- the last one is in use still
  local s, o, t = vec(1, 1, 1), nil, 0
  for i = 1, n do o = s; s = s + l[i]; t = t + o.y * 2 - s.y; if o == s then t = -1 end end
  return s, o, t
end
function T.inner (l, n)    -- (only in this turn)
  local s, t = vec(1, 1, 1), 0
  for i = 1, n do local o = s; s = s + l[i]; t = t + o.y * 2 - s.y end
  return s, t
end
-- fields that come after the constructor, all or some of them
local function late (x, y, z)
  local o = setmetatable({}, V); o.x = x; o.y = y; o.z = z; return o
end
local function late1 (x, y, z)
  local o = {z = z}; setmetatable(o, V); o.x = x; if y ~= 3 then o.y = y else o.y = "3" end; return o
end
function T.late (l, n)
  local s = late(0, 0, 0)
  for i = 1, n do s = late(s.x + l[i].x, s.y + 1, s.z - i) end
  return s
end
function T.late1 (l, n)
  local s = late1(0, 0, 0)
  for i = 1, n do local o = s; s = late1(s.y + 0, o.x + l[i].y, s.z - i); if i == n - 1 then s.x = "7" end end
  return s, type(s.y)
end
function T.latemix (l, n)
  local s = vec(0, 0, 0)
  for i = 1, n do
    if i % 3 == 0 then s = late(s.x, s.y + 1, s.z) else s = s + l[i] end
  end
  return s
end
function T.lateself (l, n)
  local s = {}; s.x = 0; s.y = 0
  for i = 1, n do local t = {}; t.x = s.x + i; t.y = s.y + l[i].y; s = t; s.z = i end
  return s
end
function T.latenew (l, n)
  local k = 0
  local W = {__newindex = function (t, f, v) k = k + 1; rawset(t, f, v * 2) end}
  local s = setmetatable({x = 1}, W)
  for i = 1, n do local t = setmetatable({x = s.x + 1}, i % 5 == 0 and W or V); t.y = i; t.z = i; s = t end
  return s, k
end
function T.same (l, n)     -- two variables with one table, which changes
  local s, o, t = vec(1, 1, 1), nil, 0
  for i = 1, n do s = s + l[i]; o = s; o.y = i; t = t + s.y; if o ~= s then t = -1 end end
  return s, o, t
end
function T.swap (l, n)
  local a, b = vec(1, 2, 3), vec(4, 5, 6)
  for i = 1, n do a, b = b + l[i], a end
  return a, b
end
function T.both (l, n)
  local a, b = vec(1, 2, 3), vec(4, 5, 6)
  for i = 1, n do a = a + b * 0.5; b = b - a; if i % 5 == 0 then b = a end end
  return a, b, a == b
end
function T.chain (l, n)    -- each has the last one in a field
  local c = {x = 0, y = false, z = 0}
  for i = 1, n do c = {x = i, y = c, z = c.z + i} end
  local k = 0; while c.y do k = k * 3 % 1001 + c.x + c.z; c = c.y end
  return k
end
function T.list (l, n)
  local s, r = vec(0, 0, 0), {}
  for i = 1, n do s = s + l[i]; if i % 4 == 1 then r[#r + 1] = s end end
  local t = 0; for i = 1, #r do t = t * 2 % 1001 + r[i].y end
  return s, t
end
function T.stop (l, n)
  local s = vec(0, 0, 0)
  for i = 1, #l do s = s + l[i]; if s:len2() > n * 10 then break end end
  return s
end
function T.whl (l, n)
  local s, i = vec(0.5, 0, 0), 0
  while true do i = i + 1; if i > n then return s end; s = s * 0.5 + l[i] end
end
function T.rep (l, n) local s, i = vec(0, 0, 0), 0; repeat i = i + 1; s = s - l[i] until i >= n; return s end
function T.nest (l, n)
  local s = vec(0, 0, 0)
  for i = 1, n do
    local t = vec(0.0, 0.0, 0.0)
    for j = 1, 5 do t = t + l[j] * i end
    s = s + t
  end
  return s
end
function T.other (l, n)    -- another class, no metatable, more keys, not a table
  local s = vec(0, 0, 0)
  for i = 1, n do
    s = s + l[i]
    if i == n - 1 then s = {x = s.x, y = s.y, z = s.z} end
    if i == n then s = {z = s.z, x = s.x, y = s.y, w = 1} end
  end
  return s, s.w
end
function T.fun (l, n)      -- a closure sees the variable
  local s, f = vec(0, 0, 0), nil
  for i = 1, n do s = s + l[i]; if i == 3 then f = function () return s end end end
  return s, f and f()
end
function T.close (l, n)
  local s, k = vec(0, 0, 0), 0
  for i = 1, n do
    local c <close> = setmetatable({}, {__close = function (o) k = k + o.v end})
    c.v = i; s = s + l[i]
  end
  return s, k
end
function T.closefor (l, n) -- the value that a loop closes
  local s, k = vec(0, 0, 0), 0
  local it = function (_, i) if i < n then return i + 1 end end
  for i in it, nil, 0, setmetatable({}, {__close = function () k = k + 1 end}) do s = s + l[i] end
  return s, k
end
function T.closetab (l, n) -- a table made here is closed
  local s, k = vec(0, 0, 0), 0
  local mt = {__close = function (o) k = k + o.v end}
  for i = 1, n do
    do local c <close> = setmetatable({v = i}, mt); s = s + l[i] end
    k = k * 2 % 1001
  end
  return s, k
end
function T.err (l, n)
  local s = vec(0, 0, 0)
  local ok, e = pcall(function () for i = 1, n + 3 do s = s + (i <= n and l[i] or nil) end end)
  return s, ok, (e:gsub("^.-:%d+: ", ""))
end
function T.nilfield (l, n)
  local s = {x = 1, y = 2, z = 3}
  for i = 1, n do s = {x = s.y, y = s.x, z = i % 6 ~= 5 and s.z or nil}; if not s.z then s.z = i end end
  return s
end

local names = {}
for k in pairs(T) do names[#names + 1] = k end
table.sort(names)
for _, k in ipairs(names) do
  local f, seen = T[k], {}
  for r = 1, 60 do
    local n = r % 20 + 1
    local t = table.pack(f(list, n))
    for j = 1, t.n do t[j] = S(t[j]) end
    t = table.concat(t, " ")
    if seen[n] == nil then seen[n] = t; print(k, n, t) end
    if seen[n] ~= t then print(k, n, "was", seen[n], "is", t) end
  end
end
-- types and classes change under way
for r = 1, 3 do
  for i = 1, 20 do list[i] = r == 1 and vec(i, i, i) or r == 2 and vec(i + 0.5, i, -i) or vec(2^53 + i, i | 1, 0.1) end
  for _, k in ipairs(names) do
    local t
    for q = 1, 40 do t = table.pack(T[k](list, 17)) end
    for j = 1, t.n do t[j] = S(t[j]) end
    print(r, k, table.concat(t, " "))
  end
end
