-- '%' and '//' of numbers of either type
local function show (x) return math.type(x) == "float" and ("%.17g"):format(x) or tostring(x) end
local function run (t, d)
  local s, r, q, z = 0, 0, 0, 0
  for i = 1, #t do
    local m, k = t[i] % d, t[i] // d
    r = r + m; q = q + k
    if math.type(m) == "integer" then s = s + 1 end
    if m == 0 then z = z + (1 / m > 0 and 1 or -1) end
  end
  return show(r) .. " " .. show(q) .. " " .. s .. " " .. z
end
local function by (t, u)
  local s = ""
  for i = 1, #t do s = s .. show(t[i] % u[i]) .. " " .. show(t[i] // u[i]) .. ";" end
  return s
end
local a, b, c = {}, {}, {}
for i = 1, 60 do
  a[i] = i % 3 == 0 and i - 30 or i - 30.0
  b[i] = i % 5 == 0 and i * 0.75 or (i - 17) * 3
  c[i] = i % 4 == 1 and 4.0 or (i % 7 - 3 == 0 and 5 or i % 7 - 3)
end
for _ = 1, 4 do
  print(run(a, 7), run(b, -4), run(b, 2.5)); print(run(a, 2)); print(run(b, -2))
  print(#by(a, c), by(b, c))
end
-- by the integer 0: an error; by 0.0 not
c[33] = 0; print(pcall(by, a, c)); c[33] = 0.0; print(#by(a, c)); a[33] = 3; print(#by(a, c))
c[33] = 0; print(pcall(by, a, c))
-- too large to be exact as a float
c[33] = 1; b[40] = (1 << 53) + 1; b[41] = math.mininteger; print(run(b, 7), run(b, 1), run(b, -1)); print(by(b, c))
-- keys that are floats, some without an integer
local function keys (t, ks)
  for i = 1, #ks do local k = ks[i]; t[k] = (t[k] or 0) + i; t[2.5] = i; t[3.0] = (t[3.0] or 1) + 1 end
  return t[0.5], t[2], t[2.5], t[3], #t
end
for _ = 1, 30 do keys({1, 2, 3}, {1.0, 0.5, 2, 2.5, 1, 0.5, 3.0}) end
print(keys({1, 2, 3}, {1.0, 0.5, 2, 2.5, 1, 0.5, 3.0}))
