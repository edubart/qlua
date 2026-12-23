-- regions: a[i + c]: the constant is added by the access, and R[i + c] gets its
-- value when somebody else looks (an exit, a frame dump, the loop's next turn)
local function show (...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = math.type(t[i]) == "float" and string.format("%.14g", t[i]) or tostring(t[i]) end
  return table.concat(t, " ")
end
local function mk (n, f)
  local t = {}
  for i = 1, n do t[i] = f and f(i) or i * 0.5 end
  return t
end
-- neighbours of a counted loop's index: ends of the range outside of the array
local function sten (v, lo, hi)
  local s = 0.0
  for r = 1, 2 do
    for x = lo, hi do s = s + v[x - 1] * 2.0 + v[x] + v[x + 1]; v[x] = s * 0.25 end
  end
  return s
end
for r = 1, 30 do sten(mk(20), 2, 19) end
print(show(sten(mk(20), 2, 19)))
for _, r in ipairs{{1, 19}, {2, 20}, {1, 20}, {2, 21}, {0, 3}, {5, 4}, {7, 7}} do
  print(r[1], r[2], (select(2, pcall(sten, mk(20), r[1], r[2]))))
  local v = mk(20); v[0] = 7.5; v[21] = 8.5; v[-1] = 9.5; v[22] = 1.5
  print(show(select(2, pcall(sten, v, r[1], r[2]))))
end
for _, k in ipairs{1, 2, 9, 19, 20} do
  for _, x in ipairs{3, "4", false} do
    local v = mk(20); v[k] = x
    print(k, x, (select(2, pcall(sten, v, 2, 19))))
  end
end
-- the largest constants, and keys that wrap around
local MX, MN = math.maxinteger, math.mininteger
local function far (t, i, n)
  local a, b, c, d
  for r = 1, n do a = t[i + 127]; b = t[i - 127]; c = t[i + 1]; d = t[i - 1]; t[i + 2] = r end
  return a, b, c, d
end
local w = mk(300); w[MX] = "max"; w[MN] = "min"
for r = 1, 30 do far(w, 130, 20) end
for _, i in ipairs{1, 128, 130, 173, 200, MX, MN, 0, -1} do print(i, show(far(w, i, 3))) end
-- the value is looked at: a store of it, a call, an error, a local that ends
local function used (t, n)
  local s = 0
  for i = 1, n do
    local j, k, l = i + 1, i + 2, i - 1
    t[j] = t[j] + 1
    if i % 7 == 0 then s = s + j * k end
    if i % 11 == 0 then t[k] = l end
    if i % 13 == 0 then s = s + select("#", j, k, l) + select(2, 0, l) end
    s = s + t[j] + t[k]
  end
  return s
end
for r = 1, 30 do used(mk(50, function (i) return i end), 40) end
print(show(used(mk(50, function (i) return i end), 40)))
print(pcall(used, mk(12, function (i) return i end), 40))
-- the source changes while the sum waits
local function moves (t, n)
  local i, s = 1, 0
  while i < n do
    local j = i + 1
    local p = t[j]
    i = i + 2
    s = s * 3 + t[j] + p; t[j] = i
    local k = i - 1
    i = k
    s = (s + t[k]) % 1000003
  end
  return s, i
end
for r = 1, 30 do moves(mk(40, function (i) return i end), 30) end
print(moves(mk(40, function (i) return i end), 30))
-- frames: all locals and temporaries, by a hook that comes while the loop runs
local log = {}
local function hook ()
  local out, i = {}, 1
  while true do
    local n, v = debug.getlocal(2, i)
    if not n then break end
    if n:sub(1, 1) ~= "(" and type(v) ~= "table" then out[#out + 1] = n .. "=" .. show(v) end
    i = i + 1
  end
  log[#log + 1] = table.concat(out, ",")
end
local function dumped (t, n, h)
  local s = 0
  for i = 1, n do
    local j, k = i + 1, i - 1
    if i == h then debug.sethook(hook, "", 1) end
    s = s + (t[j] or 0) + (t[k] or 0)
    if i == h then debug.sethook() end
  end
  return s
end
for r = 1, 30 do dumped(mk(30), 25) end
print(dumped(mk(30), 25, 20)); print(#log, log[1], log[3], log[#log])
