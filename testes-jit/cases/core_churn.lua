-- load the same chunks repeatedly, run them hot, drop and collect them while
-- other compiled code (and coroutines suspended in compiled code) are live
local src = [[
  local n, k = ...
  local t, s = {}, 0
  for i = 1, n do t[i] = i * k; s = s + t[i] % 7 end
  local f = function(x) return x + s end
  local str = ""
  for i = 1, 5 do str = str .. i end
  return f(s), str
]]
local cos = {}
for round = 1, 60 do
  local fs = {}
  for j = 1, 8 do fs[j] = assert(load(src, "=chunk" .. j)) end
  local acc = 0
  for rep = 1, 6 do for j = 1, 8 do local a, b = fs[j](20 + j, rep) acc = acc + a + #b end end
  local co = coroutine.wrap(function(n) local f = load(src) for i = 1, n do coroutine.yield((f(i, 2))) end end)
  co(5) cos[#cos+1] = co
  if #cos > 4 then local c = table.remove(cos, 1) c() end
  fs = nil
  collectgarbage()
  if round % 20 == 0 then print(round, acc) end
end
for _, c in ipairs(cos) do print(c()) end
-- string.dump round trips of hot functions
local function hot(a, b) local s = 0 for i = a, b do s = s + i * 0.5 end return s, a .. "-" .. b end
for i = 1, 100 do hot(1, 10) end
for _, strip in ipairs{false, true} do
  local d = string.dump(hot, strip)
  local g = load(d, "dumped", "b")
  local r = {}
  for i = 1, 60 do r[#r+1] = select(1, g(i, i + 3)) end
  print(strip, r[1], r[60], pcall(g, "a", 3))
  local d2 = string.dump(g, strip)
  print(d2 == d)
end
