-- A table made in the region with a field that holds an integer or a float, or anything:
-- its tag is not known when it is read again there ('vreal', ISFRESH)
local keep = {}
local function f (P, n, k)
  local s, a, b = 0, {x = 0.5, y = 1.5}
  for i = 1, n do
    local v = P[i % 4 + 1]
    a = {x = v, y = i}
    keep[i % 3] = a
    b = a.x + 1
    s = s * 0.5 + b + a.y
    if i > k then P = {2, -1, 0.25, -7} end
  end
  return s, a.x, b end
for t = 1, 30 do print(f({1.5, 2, -3, 4.25}, t * 3, 40), f({1, -2, 3, 4}, t * 3, 20)) end
local function g (P, n)
  local s, t = 0
  for i = 1, n do
    local v = P.x
    if i % 3 == 0 then v = v - 1.5 elseif i % 3 == 1 then v = -v end
    t = {x = v, y = 0} keep[1] = t
    s = s * 0.5 + t.x keep[2] = t
    if t.x < 0 then s = s + 1 end
  end
  return s, t.x end
for t = 1, 30 do print(g({x = 3}, t * 3), g({x = 2.5}, t * 5)) end
local function h (P, n)
  local s, t = 0
  for i = 1, n do
    t = {x = P[i % #P + 1], y = 0} keep[1] = t
    local x = t.x
    if x then s = s .. tostring(x) end
    if #s > 40 then s = "" end
  end
  return s, t.x end
for t = 1, 30 do print(h({3, "a", 2.5, false, -4}, t * 3)) end
