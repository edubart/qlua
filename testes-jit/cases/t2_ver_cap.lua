-- tier 2: at most T2_MAXVER versions of a region (point t2.ver.cap); then
-- a check that fails goes to tier 1.  Each of the slots a..h below fails a
-- check of its own.
-- decide: entries 45; deopts 26;
local function f(n, a, b, c, d, e, g, h)
  local s = 0
  for i = 1, n do
    s = s + a * i
    s = s + b * i
    s = s + c * i
    s = s + d * i
    s = s + e * i
    s = s + g * i
    s = s + h * i
  end
  return s
end
local v = {1, 2, 3, 4, 5, 6, 7}
for r = 0, 23 do
  local k = r % 8
  if k > 0 then v[k] = v[k] + 0.5 end
  print(f(20, v[1], v[2], v[3], v[4], v[5], v[6], v[7]))
end
