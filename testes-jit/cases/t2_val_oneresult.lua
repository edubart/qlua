-- A library function with one result, called for several: the others are nil
-- (t2.val.oneresult), not what the registers had, as the arguments.
local function swap (a, b) return b, a end
local function max (n, x, y)
  local a, b, c
  for i = 1, n do a, b, c = math.max(swap(x, y)) end
  return a, b, c
end
local function min (n, x, y)
  local a, b, c
  for i = 1, n do a, b, c = math.min(x, y, i + 0.5) end
  return a, b, c
end
local function meta (n, m)
  local a, b, c
  for i = 1, n do a, b, c = setmetatable({i}, m) end
  return type(a), b, c
end
local vals = {1, 2.5, "x", {}, false}
local function typ (n)
  local r
  for i = 1, n do
    local a, b, c = type(vals[i % 5 + 1])
    if b ~= nil or c ~= nil then r = i end
  end
  return r
end
local function new (n)
  local a, b, c = 1, 2, 3
  for i = 1, n do
    local o = {x = vals[i % 5 + 1]}
    a, b, c = type(o.x)
  end
  return a, b, c
end
for k = 1, 4 do
  print(max(50 * k, 2, 2.0^53))
  print(min(50 * k, 200, 100.5))
  print(meta(50 * k, {}))
  print(typ(50 * k), new(50 * k))
end
