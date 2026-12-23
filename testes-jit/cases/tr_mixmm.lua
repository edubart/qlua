-- tier 2: math.min and math.max of an integer and a float give one of the two, with
-- its type ('lowmixmm', tr_mixmin and tr_mixmax; points t2.mix.num, t2.cmp.fit*)
local function show(...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = math.type(t[i]) == "float" and string.format("%a", t[i]) or tostring(t[i]) end
  print(table.concat(t, " "))
end
local SRC = [[
local out = ...
return function (xs, y, n)
  local s, r = 0.0, nil
  for i = 1, #xs do
    local x = xs[i]
    local a, b = math.max(x, 0), math.min(0, x)
    local c, d = math.max(y, x), math.min(x, y)
    s = s + a * 0.5 + b * 0.25 + math.max(0, math.min(x, 7)) * 0.5
    if n then out(a, b, c, d, math.max(x, 0) // 1, (math.min(x, y))) end
    r = math.max(s, math.min(x, 1))
  end
  return s, r
end]]
local big = 1 << 53
local V = {0.0, -0.0, 0, 1, -1, 0.5, -0.5, 1/0, -1/0, 0/0, big, big + 0.0, big + 1, big + 2, -big, -big - 1, -big - 1.0,
           math.maxinteger, math.mininteger, math.maxinteger + 0.0, math.mininteger + 0.0, 3, 3.0, 7, 7.0, 7.5}
local function floats(y) local f = load(SRC, "=m")(show); for _ = 1, 4 do f({0.5, 1.5, -2.5, 3.5}, y) end return f end
for _, y in ipairs{2, 2.5} do
  local f = floats(y)
  for _, x in ipairs(V) do io.write(x == x and string.format("%a: ", x) or "nan: "); f({1.5, x}, y, true) end
  for _, z in ipairs(V) do floats(y)({0.5, 3, 1.5}, z, true) end
  for i = 11, 21 do for j = 11, 21 do f({V[i]}, V[j], true) end end
  for _, x in ipairs{"1", "x", true, {}} do print((select(2, pcall(floats(y), {0.5, x}, y, true)))) end
  print((select(2, pcall(floats(y), {0.5, 1.5}, "2", true))))
end
-- one result, as argument of another call, and returned
local function clip(x) return math.max(x - 1.5, 0) end
local function low(x) return math.min(x, 0) end
local function f(n) local s, k = 0, 0; for i = 1, n do s = s + clip(i * 0.5) - low(2.5 - i); k = k + select("#", math.max(low(i - 3.5), 0)) end return s, k end
for i = 1, 5 do show(f(10)) end
show(clip(1), clip(3), low(1), low(-1), clip(1.5))
local rmax = math.max
math.max = function (a, b) return "own" end
show(pcall(f, 10)); show(clip(1))

-- more values than registers: 'i' comes from its slot again after 'max' (the
-- self-check took the result for another value then)
do
  local max, min, abs, sqrt, ceil = rmax, math.min, math.abs, math.sqrt, math.ceil
  local function last(a, b, c, d, e, f, g, h, x) return x end
  local function low(a, b) local p, q, r = a, b, 1; return min(1, b, max(b, abs(1))) end
  local function g(n) local a, b = 1, 2.5; for i = 1, n do
    a = last(1, 2, 3, 4, 5, 6, 7, 8, max(i, b))
    b = (abs(max(b, 1)))
    b = (ceil(low(a, (b % i))))
    a = last(1, 2, 3, 4, 5, 6, 7, 8, sqrt(7))
    b = b % 77.5
  end return a, b end
  for _ = 1, 8 do show(g(30)) end
end
