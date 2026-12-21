-- native self-recursion: wraparound and compare polarity, all specialized
local MX, MN = math.maxinteger, math.mininteger
local function wrap(n, acc)
  if n <= 0 then return acc end
  local w = wrap(n - 1, acc * 1000003 + 2147483647)
  return w * 7 - acc
end
local function wrap2(n, a, b)
  if n == 0 then return a - b end
  return wrap2(n - 1, a + b, a * b) + wrap2(n - 1, b - a, 0 - a) * 3
end
local function cmps(a, b, c, d)
  if a <= 0 then return b - c + d end
  local r = 0
  if a < b then r = r + 1 end
  if a <= b then r = r + 2 end
  if a == b then r = r + 4 end
  if a ~= c then r = r + 8 end
  if not (b > 3) then r = r + 16 end
  if b >= -3 then r = r + 32 end
  if c == 7 then r = r + 64 end
  if d == 2147483647 then r = r + 128 end
  if d < -2147483648 then r = r + 256 end
  if not (c <= -5) then r = r + 512 end
  if b > d then r = r + 1024 end
  if not (b >= d) then r = r + 2048 end
  if 3 < a then r = r + 4096 end
  return r + cmps(a - 1, c, d, b) * 2
end
local function many(a, b, c, d)   -- 4 params, 8 slots
  if a < 1 then return b end
  local x = a - 1
  local y = many(x, d, b, c)
  local z = many(x - 1, y, c, a)
  return x + y * z - d
end
local function nest(n, m)  -- call result as argument of the next call
  if n <= 0 then return m end
  return nest(n - 1, nest(n - 2, m + 1) - 1) + 1
end
local function cmp1(a, b)
  if a <= 0 then return b end
  local r = 0
  if a < b then r = r + 1 end
  if a <= b then r = r + 2 end
  if a == b then r = r + 4 end
  if not (b > 3) then r = r + 16 end
  if b >= -3 then r = r + 32 end
  if b == 7 then r = r + 64 end
  if b ~= 2147483647 then r = r + 128 end
  if b < -2147483648 then r = r + 256 end
  if not (b <= -5) then r = r + 512 end
  if 3 < a then r = r + 4096 end
  if b > 9223372036854775807 - 1 then r = r + 8192 end
  return r + cmp1(a - 1, b * 3 + r) * 2
end
for _, b in ipairs{0, 1, -1, 3, 4, -3, -4, 7, -5, 2147483647, -2147483648, -2147483649, MX, MN, MX - 1} do
  local t = {} for a = 0, 25, 5 do t[#t + 1] = cmp1(a, b) end print(b, table.concat(t, " "))
end
for _, n in ipairs{0, 1, 2, 5, 40, 63, 64, 100, 119, 120, 121, 200} do
  print(n, wrap(n, MX), wrap(n, MN), wrap(n, -1), wrap(n, 0))
end
for n = 0, 12 do print(n, wrap2(n, MX, MN), wrap2(n, 3, -7), wrap2(n, MN, -1)) end
for a = 0, 30, 3 do
  print(cmps(a, 3, 7, 2147483647), cmps(a, -3, MX, MN), cmps(a, MN, MX, 0), cmps(a, 7, -5, -2147483649))
end
for a = 0, 14 do print(a, many(a, 1, 2, 3), many(a, MX, MN, -1)) end
for n = 0, 16 do io.write(nest(n, 0), " ", nest(n, MX), " ") end print()
