-- tier 2: comparisons, and functions like math.sqrt, of a value that is an
-- integer at times and a float at others (t2_ldn, t2_ldnx): with constants on
-- both sides, floats and integers, around 2^53, where an integer is not exact
-- as a float, NaN, and values that are no numbers in the end
-- decide: rejected 30;
local sqrt, exp, log = math.sqrt, math.exp, math.log
local fs = {
  function(x, f, i) return x < 3 end, function(x, f, i) return x <= 3 end,
  function(x, f, i) return x > 3 end, function(x, f, i) return x >= 3 end,
  function(x, f, i) return x == 3 end, function(x, f, i) return x ~= 3 end,
  function(x, f, i) return x < f end, function(x, f, i) return x <= f end,
  function(x, f, i) return f < x end, function(x, f, i) return f <= x end,
  function(x, f, i) return x == f end, function(x, f, i) return f == x end,
  function(x, f, i) return x < i end, function(x, f, i) return x <= i end,
  function(x, f, i) return i < x end, function(x, f, i) return i <= x end,
  function(x, f, i) return x == i end, function(x, f, i) return i ~= x end,
  function(x, f, i) return x == 2.5 end, function(x, f, i) return x > 2.5 end,
  function(x, f, i) return x == 9007199254740992.0 end,
  function(x, f, i) return x < 9007199254740993 end,
  function(x, f, i) return sqrt(x) > 1.5 end,
  function(x, f, i) return exp(x) < 9 end, function(x, f, i) return log(x) < 1 end,
}
local function count(xs, g, f, i, n)
  local c, d = 0, 0
  for k = 1, n do
    local x = xs[k % #xs + 1]
    if g(x, f, i) then c = c + k else d = d + 1 end
  end
  return c, d
end
local big = 1 << 53
local small = {1, 1.5, 3, 3.0, 2.5, 4, 7.25, -2, 0, -0.0}
local large = {big, big + 0.0, big + 1, big - 1, big + 2, -big, -big - 1, -big - 0.0,
               math.maxinteger, math.mininteger, 2^63, -2^63, 0/0, 1/0, -1/0, 2.5}
for k, g in ipairs(fs) do
  print(k, count(small, g, 3.0, 3, 300))
  print(k, count(small, g, 0/0, 2, 100))
  print(k, count(large, g, big + 0.0, big + 1, 160))
  print(k, count(large, g, -big - 0.0, -big - 1, 160))
  print(k, count(large, g, 2^63, math.maxinteger, 160))
  print(k, count(small, g, 3.0, 3, 100))
  print(k, pcall(count, {1, 2.5, "3", 3}, g, 3.0, 3, 40))
end
-- the same in loops of their own, whose code knows 'x' only as INT or FLT
local function loop(cond)
  return load("local xs, f, i, n = ...; local c, d = 0, 0 for k = 1, n do " ..
              "local x = xs[k % #xs + 1]; if " .. cond ..
              " then c = c + k else d = d + 1 end end return c, d")
end
for _, c in ipairs {"x < f", "x <= f", "f < x", "f <= x", "x == f", "x ~= f",
                    "x < i", "x <= i", "i < x", "i <= x", "x == i", "x < 3", "x >= 3",
                    "x == 9007199254740993"} do
  local g = loop(c)
  print(c, g(small, 3.0, 3, 300))
  for _, v in ipairs {big, big + 0.0, big + 1, -big, -big - 1, math.maxinteger} do
    print(c, g({v, 1, 2.5}, big + 0.0, big, 5))
    print(c, g({v, 1, 2.5}, -big - 0.0, -big, 5))
    print(c, g({v, 1, 2.5}, 2^63, big + 1, 5))
    print(c, g(small, 3.0, 3, 40))
  end
end
-- in an inlined function, which such a comparison must not keep out
local function clip(x, f) if x < 0 then return 0 elseif x > f then return f end return x end
local function sum(xs, f, n)
  local s = 0
  for k = 1, n do s = s + clip(xs[k % #xs + 1], f) end
  return s
end
for r = 1, 5 do print(sum(small, 5.5, 200), sum(small, 2, 100)) end
