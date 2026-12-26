-- 'x or y' and 'x and y' in the loop of an inlined function: the register for the
-- result is read by nobody before the test

local function vec (n, fill)
  local v = {n = n}
  for i = 1, n do v[i] = fill or 0 end
  return v
end
local function last (list, limit)
  local s
  for i = 1, #list do s = i < limit and list[i] or s or -1 end
  return s
end
local function depth (o)
  local n = 0
  while o do n = n + (o.weight or 1); o = o.up and o.up end
  return n
end

local s, t = 0, 0
for i = 1, 200 do
  local a, b = vec(3), vec(2, i % 5 == 0 and i or nil)
  s = s + a[2] + b[1] + a.n
  t = t + last(a, i % 4) + last({i, i / 2, "3"}, i % 3 + 1)
  t = t + depth {up = {weight = i, up = {up = false}}}
end
print(s, t, last({}, 1), last({1, 2}, 1), depth())
