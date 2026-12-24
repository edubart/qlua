-- The check of the tags of a range (tm_rchk) at every length: it holds for
-- floats, however the range is cut into 32, 8 and fewer.
-- decide: deopts 0;
local a = {}
for i = 1, 140 do a[i] = i + 0.5 end
local function sum (a, lo, n)
  local s = 0.0
  for i = lo, n do s = s + a[i] end
  return s
end
for lo = 1, 10 do
  local s = 0.0
  for r = 1, 5 do for n = 1, 140 do s = s + sum(a, lo, n) end end
  print(lo, s)
end
