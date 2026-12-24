-- decide: inlined: compiled 34
-- 'f(x, g(y))' of a library function g that has code in tier 1, with arguments
-- of types that vary: a call for one result, and L->top for what follows, which
-- may be run by tier 1 (t2.open.top in 'memop')

local max, min, abs, floor = math.max, math.min, math.abs, math.floor
local mt = {__sub = function (a, b) return "7" end}
local obj = setmetatable({}, mt)
local items = {
  ints = {1, 2, 3, 4, 5}, floats = {1.5, 2.5, -3.5, 4.0, 0.25},
  mixed = {1, 2.5, -3, 4.75, 5}, late = {1, 2, 3, 4, 5.5},
  strings = {1, "2.5", -3, "0x10", 5}, nan = {1, 0/0, 2.5, -0.0, 3},
  huge = {math.mininteger, 1.5, math.huge, 2, -math.huge},
  bad = {1, 2.5, 3, {}, 5}, objects = {1, 2.5, obj, 3, 4.5},
}
local names = {}
for k in pairs(items) do names[#names + 1] = k end
table.sort(names)

local fs = {
  max = function (t, n) local c = 0 for i = 1, n do c = math.max(c, math.abs(t[i % 5 + 1] - 1)) end return c end,
  max3 = function (t, n) local c = 0 for i = 1, n do c = math.max(c, i, math.abs(t[i % 5 + 1] - 1)) end return c end,
  min = function (t, n) local c = 0.5 for i = 1, n do c = min(c, abs(t[i % 5 + 1] - 2)) end return c end,
  nest = function (t, n) local c = 0 for i = 1, n do c = c + max(1, min(9, abs(t[i % 5 + 1] - 1))) end return c end,
  type = function (t, n) local c = 0 for i = 1, n do if math.type(floor(abs(t[i % 5 + 1] - 1))) == "integer" then c = c + 1 end end return c end,
  sel = function (t, n) local c = 0 for i = 1, n do c = c + select("#", i, abs(t[i % 5 + 1] - 1)) end return c end,
  list = function (t, n) local c for i = 1, n do c = {i, abs(t[i % 5 + 1] - 1)} end return #c end,
}
-- in a function that is inlined, also as its last call
local function dist (a, b) return abs(a - b) end
local function far (c, a, b) return max(c, abs(a - b)) end
fs.inl = function (t, n) local c = 0 for i = 1, n do c = max(c, dist(t[i % 5 + 1], 1)) end return c end
fs.inltail = function (t, n) local c = 0 for i = 1, n do c = far(c, t[i % 5 + 1], 1) end return c end
local order = {}
for k in pairs(fs) do order[#order + 1] = k end
table.sort(order)

local function show (ok, v)
  if not ok then return (tostring(v):gsub("^.-:%d+: ", "")) end
  return (math.type(v) or type(v)) .. ":" .. (v ~= v and "nan" or tostring(v))
end
for round = 1, 2 do
  for _, f in ipairs(order) do
    local r = {}
    for _, k in ipairs(names) do
      for _ = 1, 3 do pcall(fs[f], items.mixed, 200) end
      r[#r + 1] = k .. "=" .. show(pcall(fs[f], items[k], 200))
    end
    print(f, table.concat(r, " "))
  end
end

-- the function is another one from the middle on: any number of results
local real = math.abs
local others = {
  function (x) return real(x), 100, 200 end, function () end,
  function (x) return x, x end, function (x) return "33" end,
}
local function late (n, at, g)
  local c, t = 0, items.mixed
  for i = 1, n do
    if i == at then math.abs = g end
    c = math.max(c, math.abs(t[i % 5 + 1] - 1))
  end
  return c
end
for i, g in ipairs(others) do
  math.abs = real
  for _ = 1, 3 do late(200, 0) end
  print("late", i, show(pcall(late, 200, 150, g)))
end
math.abs = real
