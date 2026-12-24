-- Loops that are left early, by 'return' or 'break' with calls before them
-- (they get a steady node like others), and methods called behind a condition,
-- which such a node knows from the first iteration that calls them ('lacks').
local A = {}
A.__index = A
function A:near(x) return x % self.n == 0 end
function A:far(x) return x % self.n == 1 end
function A:hit(x) self.hits = self.hits + x; return self.hits end
local B = setmetatable({}, { __index = A })
B.__index = B

local function new(n) return setmetatable({ n = n, hits = 0 }, B) end

-- the first iterations do not call the method; the end of the loop calls
local function find(o, list, from)
  for i, v in ipairs(list) do
    if i >= from and o:near(v) then
      o:hit(v)
      return i, tostring(o.hits)
    end
  end
  return nil
end

local list = {}
for i = 1, 60 do list[i] = i * 3 + 1 end
local o = new(7)
for i = 1, 200 do find(o, list, i % 50) end
print(find(o, list, 1), find(o, list, 30), find(o, list, 61))
A.near = A.far  -- another method now
print(find(o, list, 1), find(o, list, 30), find(o, list, 61))
o.near = function(self, x) return x > 100 end  -- the object's own
print(find(o, list, 1), find(o, list, 30), find(o, list, 61))
o.near = nil

-- the method changes in the loop: behind a condition, by the name, by another
-- key, and in a call; and so does the object
local function change(o, how, n)
  local s, self = 0, o
  for i = 1, n do
    if i % 3 ~= 0 then s = s + (self:near(i) and 1 or 1000) end
    if i == n // 2 then
      if how == 1 then A.near = function() return true end
      elseif how == 2 then rawset(B, "near", function() return false end)
      elseif how == 3 then self[("near")] = function() return i > 10 end
      elseif how == 4 then self = new(2)
      elseif how == 5 then setmetatable(self, { __index = { near = A.far } })
      elseif how == 6 then local k = "ne"; k = k .. "ar"; self[k] = A.hit
      elseif how == 7 then break end
    end
  end
  return s
end
local near = A.near
for how = 0, 7 do
  for r = 1, 40 do
    change(new(5), how == 7 and 7 or 0, 40)
    local x = change(new(5), how, 40)
    A.near = near; B.near = nil
    if r == 1 or r == 40 then print(how, x) end
  end
end

-- a loop in another one, left by both; and one in an inlined function
local function has(o, a, b)
  for i = a, b do
    if i & 1 == 0 and o:near(i) then return i end
  end
  return false
end
local function both(o, m)
  local s = 0
  for i = 1, m do
    local k = has(o, i, i + 9)
    if k then s = s + k elseif i > 90 then print("none", i) return s end
    for j = 1, i do
      if j > 5 then break end
      if j ~= 2 then s = s + (o:far(j) and 1 or 0) end
    end
  end
  return s
end
for i = 1, 30 do both(new(4), 80) end
print(both(new(4), 80), both(new(11), 95), both(new(1 << 20), 95))

-- the ways through a counted loop: some look a method up, some do not, and the
-- one that has looked it up goes on without (they meet at the loop's end)
do
  local P = {} P.__index = P
  function P:up (n) return self.v + n end
  local C = setmetatable({}, P) C.__index = C
  local function run (o, l, n, f)
    local s = 0
    for i = 1, n do
      local x = l[i]
      if x > 0 then
        s = s + o:up(x)
        if s > 1e6 then return s, i end
      elseif x < 0 then
        s = s - 1
      else
        f(o, i)
      end
      if x == 7 then s = s + o:up(1) end
    end
    return s
  end
  local l = {}
  for i = 1, 60 do l[i] = i % 5 - 2 + (i % 11 == 0 and 7 or 0) end
  local z = {}
  for i = 1, 60 do z[i] = l[i] == 0 and 1 or l[i] end
  local o = setmetatable({v = 3, w = 1}, C)
  for i = 1, 100 do run(o, z, 60) end
  print(run(o, z, 60))
  for i = 1, 60 do print(i, run(o, l, 60, function (o, k) if k == i then C.up = function (s, n) return s.v * n end else C.up = nil end end)); C.up = nil end
  for i = 1, 60 do print(i, run(o, l, 60, function (o, k) if k == i then o.up = function (s, n) return s.v * n * 2 end end end)); o.up = nil end
end
