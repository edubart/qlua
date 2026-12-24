-- decide: compiled 111, rejected 0; entries 212;
-- tier 2: a field that is an integer in one object and a float in the next is
-- loaded without a second look at the table's size or key, where another load
-- has looked ('getq', 'getn' with s and q, ljit_s_tm.c); then objects of other
-- layouts, and fields that are no numbers, come by.
local function sums (list)
  local n, f, k = 0, 0.5, 0
  for i = 1, #list do
    local o = list[i]
    local x = o.x                 -- the size and the key
    n = n + x * 3
    local y = o.y                 -- the size is known
    if y > x then k = k + 1 end
    local z = o.x                 -- all is known
    n = n - z * y
    o.x = z + 1
    f = f + 0.5
  end
  return n, f, k
end
local function adds (list, f)     -- converted by the load
  for i = 1, #list do
    local o = list[i]
    o.x = o.w + f                 -- the size and the key
    o.y = o.y + f                 -- the size is known
    o.w = o.w * f                 -- all is known
    if i % 2 == 0 then o.w = 3; o.y = i; o.x = i end
  end
  return f
end
local function new (i)
  if i % 2 == 0 then return {x = i, y = i + 0.5, w = 3} end
  return {x = i + 0.25, y = i, w = i * 0.5}
end
local list = {}
for i = 1, 40 do list[i] = new(i) end
for r = 1, 60 do sums(list); adds(list, 0.5) end
print(sums(list))
-- other layouts: more fields, none, a metatable, a removed key
list[7] = {a = 1, b = 2, c = 3, d = 4, x = 7, y = 1.5, w = 2}
list[11] = setmetatable({x = 1, w = 2.5}, {__index = {y = 9}})
list[13] = {w = 1, y = 2, x = 3.5}
for r = 1, 30 do sums(list); adds(list, 0.5) end
print(sums(list))
for _, v in ipairs {"12", {}, false} do
  for _, k in ipairs {"x", "y", "w"} do
    local o = list[20]
    local old = o[k]
    o[k] = v
    print(k, pcall(sums, list))
    print(k, pcall(adds, list, 0.25))
    o[k] = nil
    print(k, pcall(sums, list))
    print(k, pcall(adds, list, 0.25))
    o[k] = old
  end
end
print(sums(list))
