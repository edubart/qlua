-- Comparisons of order with nil: an error, a metamethod's work, or a field that is nil
-- only at first (the region leaves there and learns the type)
local function count (list, now)
  local n = 0
  for i = 1, #list do
    local e = list[i]
    if e.late and e.deadline > now then n = n + 1 end
    if e.late and now <= e.deadline then n = n + 1 end
  end
  return n
end
local list = {}
for i = 1, 60 do list[i] = {late = false, deadline = nil} end
for k = 1, 60 do
  count(list, 30)
  if k > 20 then list[k].deadline = k; list[k].late = true end
end
print(count(list, 30), count(list, 40.5))

local mt = {__lt = function (a, b) return b == nil or a == nil end,
            __le = function (a, b) return b ~= nil and a ~= nil end}
local function meta (o, x, n)
  local s = 0
  for i = 1, n do
    if o < x then s = s + 1 end
    if x < o then s = s + 2 end
    if o <= x then s = s + 4 end
  end
  return s
end
local o = setmetatable({}, mt)
print(meta(o, nil, 200), meta(o, o, 200), meta(o, nil, 200))

local function less (a, b, n)
  local s = 0
  for i = 1, n do
    if i == n then a = nil end
    if a < b then s = s + i end
  end
  return s
end
for k = 1, 5 do print(pcall(less, 1, 2, 100)) end
print(pcall(function (t) for i = 1, 100 do if t.x > 1 then t.y = i end end end, {}))
print(pcall(function (t) for i = 1, 100 do if t.x <= t.y then t.z = i end end end, {x = 1}))
