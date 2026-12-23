-- tables indexed by floats: one with an integer value is converted in line (both
-- tiers); one with a fraction, too large or NaN is a key of its own
local MX, MN = math.maxinteger, math.mininteger
local function show (...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = (tostring(t[i]):gsub("%-nan", "nan")) end
  return table.concat(t, " ")
end
local function mk (n)
  local t = {}
  for i = 1, n do t[i] = i * 1.5 end
  t[0] = 0.25; t[-3] = -3.5; t[MX] = 1e10; t[MN] = -1e10; t[2^53] = 53.0
  t[0.5] = 5.5; t[2^63] = 63.5; t[-2^70] = 70.5; t[1/0] = 0.125
  return t
end
local function get (t, x, n)
  local s = 0.0
  for i = 1, n do s = s * 0.5 + t[x] end
  return s
end
local function set (t, x, v, n)
  for i = 1, n do t[x] = v; v = v + 1.0 end
  return t[x]
end
local t = mk(20)
for r = 1, 10 do get(t, 3.0, 40); set(t, 4.0, 1.0, 40) end
for _, x in ipairs{1.0, 20.0, 21.0, 0.0, -0.0, -3.0, 0.5, 1.5, 2^53, 2^63, -2^63, 2^63 - 1024, -2^70, 1/0, -1/0,
                   0/0, 7, MX, MN, "3", 3.0} do
  print(show(x, select(2, pcall(get, t, x, 3))))
  print(show(x, select(2, pcall(set, t, x, 2.5, 3))))
  if x == x then print(show(x, t[x], math.type(next({[x] = 1})))) end
end
-- the metamethods get the key as it is
local log = {}
local p = setmetatable({1.0, 2.0}, {
  __index = function (_, k) log[#log + 1] = show("get", k); return 9.0 end,
  __newindex = function (_, k, v) log[#log + 1] = show("set", k, v) end})
for r = 1, 10 do get(p, 2.0, 40); set(p, 1.0, 1.0, 40) end
print(get(p, 3.0, 2), get(p, 3, 2), set(p, 3.0, 1.0, 2), get(p, 1.5, 1))
print(table.concat(log, "; "))
-- an integer that becomes a float in the loop (n / 2), and all types of values
local function halves (v, n)
  local j = 0
  for i = 0, n - 2 do
    if i < j then v[i + 1], v[j + 1] = v[j + 1], v[i + 1] end
    local k = n / 2
    while k <= j do j = j - k; k = k / 2 end
    j = j + k
  end
end
for r = 1, 30 do
  local v = {}
  for i = 1, 64 do v[i] = r % 3 == 0 and i or r % 3 == 1 and i + 0.5 or tostring(i) end
  halves(v, 64)
  if r > 27 then print(table.concat(v, " ")) end
end
-- more keys and values than registers; the key is used again
local function wide (t, n)
  local a, b, c, d, e, f, g, h = 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0
  local s = 0
  for i = 1, n do
    local x, y = t[a] + t[h], t[b] * t[g]
    t[c] = x; t[d] = y; t[e] = i; s = s + t[e]
    t[f] = t[c] - t[d]
    a, b, c, d, e, f, g, h = h, a, b, c, d, e, f, g
    if t[a] > 1e3 then t[a] = 1.0 end
    if t[b] < -1e3 then t[b] = -1.0 end
  end
  return s, a, b, c, d, e, f, g, h
end
local w = {}
for i = 1, 8 do w[i] = i * 0.5 end
for r = 1, 12 do print(wide(w, 20 + r)) end
print(table.concat(w, " "))
