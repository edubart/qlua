-- regions: a variable that is an integer on one path and a float on the
-- other has no type where they meet; each use finds out by itself (a version
-- that takes any number).  On a third path it may bring no number
local function weight (n)
  local s, t, u = 0.0, 0.0, 1.0
  for i = 1, n do
    local w = 0
    if i & 1 == 0 then w = u * 0.5 end
    s = s + w; t = t + w * u; u = 1.0 + (w - t) * 1e-3
  end
  return s, t, u
end
local function steps (n)
  local s, t = 0.0, 0.0
  for i = 1, n do
    local w
    if i % 3 == 0 then w = 2 elseif i % 3 == 1 then w = 0.5 else w = 1 end
    s = s + w * 1.5; t = t + (s - w) * w * 0.25
  end
  return s, t
end
local T = setmetatable({}, {__mul = function (a, b) return 0.125 end})
local function third (n)
  local s = 0.0
  for i = 1, n do
    local w
    if i % 3 == 0 then w = 2 elseif i % 3 == 1 then w = T else w = 0.5 end
    s = s + w * 1.5
  end
  return s
end
for r = 1, 8 do
  print(weight(60)); print(steps(60)); print(third(200))
end
