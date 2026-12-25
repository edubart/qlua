-- tier 2: math.min and math.max of an integer and a float give one of the two, with
-- its type ('lowmixmm', tr_mixmin and tr_mixmax; points t2.mix.num, t2.mix.tie)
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

-- the greatest so far, from an integer on: the integer or the float, until one of
-- them is greater, and as the source of the copy that stays
do
  local max, min = rmax, math.min
  local function run(m, k, n) for i = 1, n do m = max(m, i / 4); k = min(k, 9 - i // 2 * 0.5); end return m, k end
  for _, v in ipairs{0, -3, 5, 0.0, 1 << 53, (1 << 53) + 1, math.maxinteger, math.mininteger, 1/0, 0/0} do
    show(run(v, v, 5)); show(run(v, v, 60))
  end
  local function two(m, k, n)
    for i = 1, n do
      if m < 50 then m = min(k, m) end
      k = min(m + 1, i // 1.0); m = max(k, m)
    end
    return m, k
  end
  for i = 1, 8 do show(two(i % 2, 0, 60)); show(two(math.mininteger, math.mininteger, 60)) end
  -- three operands, one of which is no number at last
  local function three(t, n) local m = 0; for i = 1, n do m = max(m, i, t[i]) end return m end
  local t = {}
  for i = 1, 60 do t[i] = i + 0.5 end
  for _ = 1, 5 do show(three(t, 60)) end
  t[50] = "x"; show(pcall(three, t, 60)); t[50] = "70"; show(pcall(three, t, 60))
end

-- the result goes to the float: from math.huge on over integers, and limits
do
  local max, min = rmax, math.min
  local function range(t) local lo, hi = 1/0, -1/0
    for i = 1, #t do lo = min(lo, t[i]); hi = max(t[i], hi) end return lo, hi end
  local function clamp(t) local s = 0.0
    for i = 1, #t do local x = t[i]; x = max(x, 0); x = min(255, x); s = s * 0.5 + x end return s end
  local ints, floats = {}, {}
  for i = 1, 60 do ints[i] = i * 37 % 101 - 50; floats[i] = i * 37 % 101 * 7 - 200.5 end
  for _ = 1, 4 do show(range(ints)); show(clamp(floats)) end
  for _, v in ipairs{0/0, 1/0, -1/0, -0.0, 255.0, 1 << 53, (1 << 53) + 1, math.mininteger, "7"} do
    ints[50], floats[50] = v, v
    show(pcall(range, ints)); show(pcall(clamp, floats))
  end
end
