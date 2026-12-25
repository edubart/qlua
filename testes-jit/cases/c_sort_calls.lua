-- 'table.sort' with an order function: what the function can do meanwhile
math.randomseed(6, 1)
local R = math.random
local function rnd(n) local t = {} for i = 1, n do t[i] = R(n) end return t end
local function show(t, n) local r = {} for i = 1, n or #t do r[i] = tostring(t[i]) end return table.concat(r, " ") end
local function less(a, b) return a < b end
for _, n in ipairs{1, 2, 3, 4, 7, 40, 200} do
  for _, f in ipairs{less, function (a, b) return a > b end, math.ult, function (...) local a, b = ... return a < b end,
                     function (a, b, c, d) return a < b and c == nil and d == nil end, function (a, b) if a < b then return 0 end end} do
    local t = rnd(n) table.sort(t, f) print(n, show(t))
  end
end
-- wrong order functions: every pair in order, none, by turns
for _, n in ipairs{2, 3, 4, 5, 20, 90} do
  local k = 0
  for _, f in ipairs{function () return true end, function () return false end, function () end, function (a, b) return a <= b end,
                     function () k = k + 1 return k % 3 == 0 end, function (a) return a % 2 == 0 end} do
    local t = rnd(n) print(n, pcall(table.sort, t, f)) print(show(t))
  end
end
-- it raises errors, yields, looks around
print(pcall(table.sort, rnd(9), function (a, b) if a == b then error("same") end return a < b end))
print(pcall(table.sort, rnd(9), function (a, b) error({}) end) == false, pcall(table.sort, {1, {}, 2}, less))
print(coroutine.resume(coroutine.create(function () table.sort({3, 2, 1}, function (a, b) coroutine.yield() return a < b end) end)))
local where table.sort({2, 1}, function (a, b) where = debug.traceback("at") local i = debug.getinfo(2, "S") print(i.what) return a < b end)
print((where:match("^at.-%[C%][^\n]*")))
-- it changes the table: items go, come, move out of the array, get a metatable
for n = 1, 6 do
  for case = 1, 6 do
    local t, k = rnd(12 + n), 0
    print(n, case, pcall(table.sort, t, function (a, b)
      k = k + 1
      if k == n * 4 then
        if case == 1 then t[5] = nil elseif case == 2 then t[3] = 99 elseif case == 3 then for i = 1, 100 do t[-i] = i end
        elseif case == 4 then for i = 1, 12 + n do t[i] = nil end collectgarbage()
        elseif case == 5 then for i = 1, 12 + n do t[i] = nil end setmetatable(t, {__index = function (_, i) return i end, __newindex = function (t, i, v) rawset(t, i, v) end})
        else for i = 13, 300 do t[i] = i end end
      end
      return (a or 0) < (b or 0)
    end)) print(show(t, 14 + n))
  end
end
-- it needs a larger stack, sorts itself, makes garbage of what it compares
local function deep(n) if n == 0 then return 0 end return 1 + deep(n - 1) end
local t = rnd(30) table.sort(t, function (a, b) return a + deep(a * 40) < b + deep(b * 40) end) print(show(t))
print(coroutine.wrap(function () local t = rnd(20) table.sort(t, function (a, b) deep(300) return a < b end) return show(t) end)())
local wide = load("return function (a, b) return a < b and select('#'" .. (", a"):rep(230) .. ") == 230 end")()
print(coroutine.wrap(function () local t = rnd(20) table.sort(t, wide) return show(t) end)())
t = rnd(12) table.sort(t, function (a, b) local s = {b, a} table.sort(s, less) return s[1] == a and a ~= b end) print(show(t))
local depth = 0
local function nest(a, b) depth = depth + 1 table.sort({2, 1}, nest) return a < b end
local ok, e = pcall(table.sort, {2, 1}, nest) print(ok, depth > 150, (e:gsub("^.-:%d+: ", "")))
collectgarbage("generational")
t = {} for i = 1, 400 do t[i] = {R(50), i} end
table.sort(t, function (a, b) local x, y = {a[1], a[2]}, {b[1], b[2]} if x[1] ~= y[1] then return x[1] < y[1] end return x[2] < y[2] end)
local s = 0 for i = 1, 400 do s = s * 31 + t[i][1] * t[i][2] & 0xffffffff end print(s)
collectgarbage("incremental") collectgarbage()
-- with metatables, and an order function that is changed by a hook
t = setmetatable({}, {__len = function () return 9 end, __index = function (_, i) return 5 * i % 9 end, __newindex = function (t, i, v) rawset(t, i, v) end})
table.sort(t, less) print(show(t))
print(pcall(table.sort, setmetatable({}, {__len = function () return math.maxinteger end}), less))
print(pcall(table.sort, 5, less), pcall(table.sort, "abc", less))
local calls = 0
debug.sethook(function () calls = calls + 1 end, "c") t = rnd(20) table.sort(t, less) debug.sethook() print(show(t), calls)
t = rnd(20) local on = 0
table.sort(t, function (a, b) on = on + 1 if on == 10 then debug.sethook(function () calls = calls + 1 end, "l") end return a < b end) debug.sethook() print(show(t), calls)
-- nothing to sort: neither the order function nor the items matter
for _, t in ipairs{{}, {{}}, setmetatable({}, {__len = function () return 1 end})} do
  print(pcall(table.sort, t), pcall(table.sort, t, error), pcall(table.sort, t, nil, 1), pcall(table.sort, t, 5))
end
print(pcall(table.sort, {n = 1}, error), pcall(table.sort, {1, 2}, 5))
-- partitions as uneven as can be (the order function decides as late as it
-- can), so that the pivots become random
local v, p, last, cand = {}, {}, 0, 0
for i = 1, 400 do v[i], p[i] = 401, i end
table.sort(p, function (x, y)
  if v[x] == 401 and v[y] == 401 then last = last + 1 v[x == cand and x or y] = last end
  if v[x] == 401 then cand = x elseif v[y] == 401 then cand = y end
  return v[x] < v[y]
end)
for _, f in ipairs{function (x) return v[x] end, function (i) return v[p[i]] end} do
  for _, g in ipairs{function (x) return x end, function (x) return x + 0.5 end, function (x) return ("%09d"):format(x) end} do
    for _, order in ipairs{false, less} do
      local t = {} for i = 1, 400 do t[i] = g(f(i)) end
      table.sort(t, order or nil)
      local bad, sum = 0, 0
      for i = 1, 400 do
        if i > 1 and t[i] < t[i - 1] then bad = bad + 1 end
        sum = sum + t[i]
      end
      print(bad, sum)
    end
  end
end
