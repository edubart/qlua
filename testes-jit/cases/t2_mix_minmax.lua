-- math.min and math.max with a start of another type than the items: the
-- result is an integer or a float from turn to turn, and each type has its way.
local min, max = math.min, math.max
local function low (t, x) local m = x for i = 1, #t do m = math.min(m, t[i]) end return m end
local function high (t, x) local m = x for i = 1, #t do m = math.max(t[i], m) end return m end
local function both (t, x)
  local a, b, n = x, x, 0
  for i = 1, #t do
    a = min(a, t[i]); b = max(b, t[i])
    if a == b then n = n + 1 end
    if i % 16 == 0 then a, b = t[i], x end
  end
  return a, b, n
end
local function three (t, x)
  local m = x
  for i = 2, #t do m = math.max(m, t[i], t[i - 1]) end
  return m
end
local ints, flts, mix = {}, {}, {}
for i = 1, 60 do
  ints[i] = i * 37 % 61 - 30; flts[i] = ints[i] + 0.5
  mix[i] = i % 3 == 0 and flts[i] or i % 5 == 0 and ints[i] + 0.0 or ints[i]
end
local tie = {}
for i = 1, 40 do tie[i] = i % 2 == 0 and 3 or 3.0 end  -- the first of equals stays
local big = {}
for i = 1, 40 do big[i] = math.maxinteger - i end
local starts = { math.huge, -math.huge, 0, 0.0, -0.0, 3, 3.0, 0/0, 2^63, math.mininteger }
local function one (f, t, x)
  local a, b, c = f(t, x)
  if a ~= a then a = "nan" end
  if b ~= b then b = "nan" end
  io.write(tostring(a), " ", tostring(b), " ", tostring(c), "; ")
end
for r = 1, 3 do
  for _, t in ipairs { ints, flts, mix, tie, big } do
    for _, f in ipairs { low, high, both, three } do
      for i = 1, #starts do
        for k = 1, 20 do f(t, starts[i]) end
        one(f, t, starts[i])
      end
      print()
    end
  end
end
-- a position that is an integer or a float is no reason to ask for the string's type
local function bytes (s, t) local n = 0 for i = 1, #t do n = n + (s:byte(t[i] % 5) or 7) end return n end
for i = 1, 40 do bytes("hello", tie); bytes("hello", ints) end
print(bytes("hello", tie), bytes("hello", ints))

-- something that is no number, and another function
ints[50] = "7"
print(pcall(low, ints, math.huge)); print(pcall(both, ints, 0.5))
ints[50] = {}
print(pcall(high, ints, 0.5) == false)
ints[50] = 1
math.min = function (a, b) return b end
print(low(ints, 1.5), low(flts, 1))
