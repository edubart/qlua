-- tier 2: NaN/-0/inf compares in every operator and polarity, int/float mixes
local nan, inf = 0/0, 1/0
local function fmt(x)
  if type(x) ~= "number" then return tostring(x) end
  if x ~= x then return "nan" end
  if math.type(x) == "float" then return string.format("%.17g", x) .. ((x == 0 and 1/x < 0) and "(-0)" or "") .. "f" end
  return tostring(x)
end
local out = {}
local function P(...) local t = {...}; for i = 1, select('#', ...) do t[i] = fmt(t[i]) end; out[#out+1] = table.concat(t, ",") end
-- NaN compares, every operator/polarity, register vs register and vs const
local vals = {nan, -nan, 0.0, -0.0, 1.5, -inf, inf, 3.0}
for _, a in ipairs(vals) do
  for _, b in ipairs(vals) do
    local c = 0
    for i = 1, 4 do
      if a < b then c = c + 1 end
      if a <= b then c = c + 2 end
      if a == b then c = c + 4 end
      if a ~= b then c = c + 8 end
      if not (a < b) then c = c + 16 end
      if not (a <= b) then c = c + 32 end
      if a > b then c = c + 64 end
      if a >= b then c = c + 128 end
      if a < 3 then c = c + 256 end
      if a <= 3 then c = c + 512 end
      if a > 3 then c = c + 1024 end
      if a >= 3 then c = c + 2048 end
      if a == 3 then c = c + 4096 end
      if a ~= 3 then c = c + 8192 end
      if not (a > 3) then c = c + 16384 end
      if not (a >= 0) then c = c + 32768 end
      if a == 1.5 then c = c + 65536 end
      if 1.5 < a then c = c + 131072 end
      if not (a == 1.5) then c = c + 262144 end
    end
    P(a, b, c)
  end
end
-- while loops with NaN-sensitive conditions
for _, x0 in ipairs(vals) do
  local x, n = x0, 0
  while not (x >= 10) and n < 5 do x = x + 1; n = n + 1 end
  local y, m = x0, 0
  while y < 10 and m < 5 do y = y + 1; m = m + 1 end
  P(x0, x, n, y, m)
end
-- -0.0 and inf arithmetic
for _, a in ipairs(vals) do
  local s, p, q, u = -0.0, 1.0, 0.0, 0
  for i = 1, 3 do s = s + a * 0.0; p = p * a; q = -q; u = 0.0 * -1 end
  local z = a; for i = 1, 3 do z = -z end
  local d = 0; for i = 1, 2 do d = a / 0 end
  local d2 = 0; for i = 1, 2 do d2 = (a - a) / -0.0 end
  P(a, s, p, q, u, z, d, d2)
end
-- int/float mixing
local mi, ma = math.mininteger, math.maxinteger
for _, a in ipairs({0, 1, -1, 7, -7, mi, ma, 2^53, 2^53 + 1, -(2^53)}) do
  local r1, r2, r3, r4, r5, r6
  for i = 1, 3 do
    r1 = a + 0.5; r2 = a * 2; r3 = a / 2; r4 = a - 1; r5 = a + i; r6 = -a
  end
  local cc = 0
  for i = 1, 2 do
    if a < 2^53 then cc = cc + 1 end
    if a == 2^53 then cc = cc + 2 end
    if a <= -(2^53) then cc = cc + 4 end
    if a < 0.5 then cc = cc + 8 end
    if a > -0.5 then cc = cc + 16 end
  end
  P(a, r1, r2, r3, r4, r5, r6, cc)
end
print(table.concat(out, "\n"))
