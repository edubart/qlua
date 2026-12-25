-- numbers given to inlined functions are constants in them ('argk'), constants
-- are stored when something needs them ('defconst'), and 'a and b or c' does not
-- test a number ('onlyway')
local N = 400

-- all kinds of arithmetic and comparisons, integers and floats, both sides
local ops = {
  function (x, k) return x + k end, function (x, k) return x - k end,
  function (x, k) return x * k end, function (x, k) return x / k end,
  function (x, k) return x // k end, function (x, k) return x % k end,
  function (x, k) return x ^ k end, function (x, k) return x & k end,
  function (x, k) return x | k end, function (x, k) return x ~ k end,
  function (x, k) return x << k end, function (x, k) return x >> k end,
  function (x, k) return x < k and 1 or 2 end, function (x, k) return x <= k and 1 or 2 end,
  function (x, k) return x == k and 1 or 2 end, function (x, k) return x > k and 1 or 2 end,
  function (x, k) return k + x end, function (x, k) return k * x end,
  function (x, k) return k - x end, function (x, k) return x ~= k and k or x end,
}
local src = [[
local op, from, N = ... local s = 0
for i = 1, N do local x = i %s from; s = s * 0.5 + op(x, %s) end return s]]
for i, op in ipairs(ops) do
  local r = {}
  for _, k in ipairs{"3", "-1", "7.0", "0.5", "1000000", "9007199254740993"} do
    for _, how in ipairs{"+", "*"} do
      local bits = i >= 8 and i <= 12
      if not (bits and (k == "0.5" or how == "*")) then
        r[#r + 1] = string.format("%.14g", load(src:format(how, k))(op, how == "+" and 5 or 0.25, N))
      end
    end
  end
  print(i, table.concat(r, " "))
end
-- 2^53 + 1 is no float: not equal, and larger
local function same (x, k) return k == x end
local function less (x, k) return x < k end
local function more (x, k) return k < x end
local function big (x, n) local c = 0
  for i = 1, n do
    if same(x, 9007199254740993) then c = c + 1 end
    if less(x, 9007199254740993) then c = c + 1000 end
    if more(x, 9007199254740993) then c = c + 1000000 end
  end return c end
print(big(2.0^53, N), big(2.0^53 + 2, N))
-- through two functions, and in a loop
local function clamp (x, a, b) return x < a and a or x > b and b or x end
local function unit (x, o) return clamp(x, o, 1) end
local function sum (x, k, m) for _ = 1, m do x = x + k end return x end
local function nest (n) local s = 0
  for i = 1, n do s = s + unit(i * 0.004 - 0.2, 0) + sum(i, 3, 4) + clamp(i, 10, 300) end
  return s end
print(nest(N))
-- constants that are stored late: to fields, items, calls and results
local function three (a) return a, 7, "s", 2.5 end
local function late (n) local t, s = {}, 0
  for i = 1, n do
    local a, b, c, d = three(i)
    t[i % 4 + 1] = i % 3 == 0 and b or d; t.x = c; t.y = b
    s = s + b * d + #c + select("#", b, c, d)
  end
  return s, t[1], t[2], t[3], t[4], t.x, t.y end
print(late(N))
-- a loop whose code wants a constant before it in a register, but only for
-- some types: its start loaded a slot where it was not stored yet (the
-- self-check of the 'check' build sees it at threshold 0)
local turns = load([==[
return function (n, at, late)
  local a, b, c, d = 2.0, 2.0, 0.0, 2.0
  for i = 1, n do
    d = b + a
    if i == at then b = "7" end
    a = math.min(d, c, 2.0)
    if i % 2 == 0 then d = math.floor(a)
    else c = ((math.type(d) == "float") and a or 1) end
    if late then print(a, b, c, d) end
  end
  return a, b, c, d
end]==], "=f", "t", {math = {min = math.min, floor = math.floor, type = math.type}})()
print(turns(1, 9)); print(turns(4, 1)); print(turns(1, 9))
