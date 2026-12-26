-- integers above 2^53 that math.max or min takes from items of either number type stay
-- exact where the result is compared or floored ('vexacts')
local B = (1 << 53) + 1
local function k (t)
  local s
  for i = 1, 3 do s = math.max(t[i], t[i + 1]) == 2^53 end
  return s
end
for i = 1, 300 do k{2, 3, 4, 4}  k{2.5, 3, 3.5, 2} end
print(k{1, 2, B, 1})
local function f (t)
  local s
  for i = 1, 3 do s = math.floor(math.min(t[i], 1/0)) end
  return s
end
for i = 1, 300 do f{2, 3, 4}  f{2.5, 3, 3.5} end
print(f{1, 2, B})
