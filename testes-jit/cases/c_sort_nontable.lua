-- table.sort with an order function and what is no plain array: values with metamethods, keys in the hash part
local function less(a, b) return a < b end
local store = {5, 3, 9, 1, 7, 2}
debug.setmetatable(0, {__index = function(_, i) return store[i] end, __newindex = function(_, i, v) store[i] = v end,
  __len = function() return #store end})
table.sort(1, less); print(table.concat(store, " "))
debug.setmetatable(0, nil)
print(pcall(table.sort, 1, less))
local h = {[4] = 1}
for i = 3, 1, -1 do h[i] = i * 3 % 7 end
table.sort(h, function(a, b) return a > b end); print(table.concat(h, " "))
local log = {}
local p = setmetatable({}, {__index = function(_, i) return store[i] end, __newindex = function(_, i, v) log[#log + 1] = i; store[i] = v end,
  __len = function() return 5 end})
table.sort(p, function(a, b) return a > b end); print(table.concat(store, " "), table.concat(log, " "))
print(table.concat(p, ","), pcall(table.concat, p, ",", 1, 9))
-- an order that parts badly (McIlroy: the function decides values as it is asked), so that pivots become random
local function killer(n)
  local val, gas, solid, cand, t = {}, n + 1, 0, 0, {}
  for i = 1, n do val[i] = gas; t[i] = i end
  table.sort(t, function(x, y)
    if val[x] == gas and val[y] == gas then solid = solid + 1; val[x == cand and x or y] = solid end
    if val[x] == gas then cand = x elseif val[y] == gas then cand = y end
    return val[x] < val[y]
  end)
  return val
end
local bad = killer(1200)
for k, conv in ipairs { math.tointeger, function(x) return x + 0.5 end, function(x) return ("%05d"):format(x) end } do
  for order = 0, 1 do
    local t, ok = {}, true
    for i = 1, #bad do t[i] = conv(bad[i]) end
    table.sort(t, order == 1 and less or nil)
    for i = 2, #t do ok = ok and t[i - 1] <= t[i] end
    print(k, order, ok, t[1], t[#t])
  end
end
-- strings in the order of a locale (glibc always has C.UTF-8), few and many
for _, loc in ipairs {"C.UTF-8", "en_US.UTF-8"} do
  if os.setlocale(loc, "collate") then
    for _, n in ipairs {2, 3, 9, #bad} do
      local t, u = {}, {}
      for i = 1, n do t[i] = n == #bad and ("%05d"):format(bad[i]) or ("%s\0%d"):format(string.char(65 + i * 7 % 26, 97 + i * 5 % 26), i % 9); u[i] = t[i] end
      table.sort(t); table.sort(u, less)
      local ok = true
      for i = 2, n do ok = ok and t[i] == u[i] and not (t[i] < t[i - 1]) end
      print(ok, (table.concat(t, " ", 1, 2):gsub("%z", ".")))
    end
  end
end
os.setlocale("C")
