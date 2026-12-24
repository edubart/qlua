-- integers compared with floats, in loops that saw both: exactly, also where
-- the integer has no float of its own (above 2^53), with NaN and infinities,
-- and next to other types, which leave the loop
local MX, MN = math.maxinteger, math.mininteger
local P53 = 1 << 53
local vals = {0, -0.0, 1, 1.0, 1.5, -1, P53, P53 + 1, P53 + 2, P53 - 1, 2.0^53, 2.0^53 + 2, 2.0^53 - 1,
              -P53, -P53 - 1, -P53 + 1, -2.0^53, -2.0^53 - 2, MX, MN, MX - 512, 2.0^63, -2.0^63, 2.0^62, 1 << 62,
              (1 << 62) + 1, 2.0^63 - 1024, 1e308, 1/0, -1/0, 0/0}
local function items (t, x, n)
  local s = 0
  for i = 1, n do
    local v = t[i]
    if v < x then s = s * 3 + 1 else s = s * 3 end
    if x < v then s = s * 3 + 1 end
    if v <= x then s = s * 3 + 2 end
    if x <= v then s = s * 3 + 1 end
    if v == x then s = s * 5 + 1 end
    if v ~= x then s = s * 3 + 1 end
    s = s % 1000000007
  end
  return s
end
local function values (t, x, n)
  local s = 0
  for i = 1, n do
    local v = t[i]
    local a, b, c, d, e = v < x, v > x, v <= x, v >= x, v == x
    s = (s * 32 + (a and 1 or 0) + (b and 2 or 0) + (c and 4 or 0) + (d and 8 or 0) + (e and 16 or 0)) % 1000000007
  end
  return s
end
for r = 1, 30 do
  for k, x in ipairs(vals) do
    local a, b = items(vals, x, #vals), values(vals, x, #vals)
    if r % 10 == 1 then print(k, a, b) end
  end
end
-- each pair for itself
for _, x in ipairs(vals) do
  local s = {}
  for i, v in ipairs(vals) do s[i] = items({v}, x, 1) .. " " .. values({v}, x, 1) end
  print(table.concat(s, ","))
end
-- the least and the greatest so far
local function least (t, n)
  local lo, hi, at = math.huge, -math.huge, 0
  for i = 1, n do
    if t[i] < lo then lo, at = t[i], i end
    if hi < t[i] then hi = t[i] end
  end
  return lo, hi, at
end
local ints = {}
for i = 1, 50 do ints[i] = (i * 37 + 11) % 53 end
for r = 1, 40 do
  ints[r] = r % 3 == 0 and r + 0.5 or r % 7 == 0 and P53 + r or ints[r]
  local lo, hi, at = least(ints, 50)
  if r % 5 == 0 then print(lo, hi, at, math.type(lo), math.type(hi)) end
end
-- other types
local M = setmetatable({}, {__lt = function (a, b) return type(a) == "table" end, __le = function () return true end})
for _, bad in ipairs{"x", false, {}, M} do
  local t = {table.unpack(vals)}
  t[7] = bad
  print(select("#", pcall(items, t, 1.0, 20)), (pcall(items, t, 1.0, 20)), (pcall(items, t, 5, 20)))
end
print(items({M, 1, 2.5, M}, 2, 4), items({M, 1, 2.5, M}, 2.5, 4))
