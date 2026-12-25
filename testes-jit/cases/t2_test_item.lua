-- tier 2: an item of any type that is tested first ('local v = t[k]; if not v ...').
-- decide: deopts 1;
local function fill (t, n)
  local s, made = 0, 0
  for i = 1, n do
    local k = i % 40 + 1
    local v = t[k]
    if not v then v = k * 2; t[k] = v; made = made + 1 end
    s = s + v
  end
  return s, made
end
local function count (t, n)
  local c, last = 0
  for i = 1, n do
    local v = t[i % 40 + 1]
    if v then c = c + 1; last = v end
  end
  return c, last
end
local up = setmetatable({}, {__index = function (_, k) return k == 7 and 100 end})
for _ = 1, 3 do print(fill({}, 2000)) end
print(fill(up, 2000))
local mixed = {}
for i = 1, 40 do mixed[i] = i % 4 == 0 and "s" .. i or i % 4 == 1 and i or i % 4 == 2 end
print(count(mixed, 2000)); mixed[5] = nil; mixed[41] = "out"
print(count(mixed, 2000)); mixed[40] = {}
print(type(select(2, count(mixed, 79))), count({1, 2, 3}, 2000))
print(count(setmetatable({nil, 2}, {__index = {5}}), 2000))
