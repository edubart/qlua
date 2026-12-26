-- recursion: of the innermost call only the ways to a return without an effect are inlined
local function fib (n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
local function depth (t) if t == nil then return 0, "nil" end
  local l, r = depth(t[1]), depth(t[2])
  return 1 + (l > r and l or r), "node" end
local function make (n) if n == 0 then return nil end return {make(n - 1), make(n - 2 < 0 and 0 or n - 2)} end
print(fib(15), depth(make(9)))
-- t2.val.wayargs: the parameters change before it is known that the call is made
local function args (n, a, b)
  if a == 3 then a = 1 elseif a == 1 then a = 3; b = b and b + 1 end
  if n == 0 then return b end
  if b == nil then b = 2 end
  return args(n - 1, (a + 1) % 4, b + a) + args(n - 1, a, b % 5)
end
for i = 1, 40 do args(6, i % 4, i) end
print(args(7, 0, 1), args(7, 3, 5), args(7, 1))
local function few (n, a, b) if n <= 0 then return b end return few(n - 1, n) or few(n - 2) or n end
local s = 0
for i = 1, 60 do s = s + (few(i % 9) or 1) end
print(s)
-- t2.val.wayeffect: the comparison calls a function that counts
local count = 0
local mt = {__lt = function (x, y) count = count + 1; return x.v < y.v end}
local function num (v) return setmetatable({v = v}, mt) end
local nums = {}
for i = 0, 12 do nums[i] = num(i) end
local two = nums[2]
local function fibo (n) if n < two then return n.v end return fibo(nums[n.v - 1]) + fibo(nums[n.v - 2]) end
for i = 1, 12 do print(fibo(nums[i]), count) end
-- results that nobody takes or that are not there, and an error on the way
local function walk (n, f)
  if n == 0 then return end
  walk(n - 1, f); walk(n - 2 < 0 and 0 or n - 2, f)
  if n == 1 then f() end
  local x, y = walk(n - 1, f)
  return x, y, n
end
local c = 0
walk(9, function () c = c + 1 end)
print(c, walk(5, function () c = c + 1 end))
print(pcall(walk, 9, function () c = c + 1; if c == 1100 then error("stop", 0) end end), c)
print(pcall(fib, "x"), pcall(fib, {}))
-- a longer one, which is inlined only so, also in a loop
local function sum (t, from)
  if t == nil then return from end
  local s, n = from, 0
  for i = 1, 3 do s = s + i * from % 5; n = n + 1 end
  for i = 1, #t do s = s + sum(t[i], n + i) end
  s = sum(t.left, s) + sum(t.right, n)
  return s - n, s
end
local function tree (n)
  if n == 0 then return nil end
  return {left = tree(n - 1), right = tree(n - 3 < 0 and 0 or n - 3), n % 2 == 0 and {} or tree(n - 4 < 0 and 0 or n - 4)}
end
for i = 1, 12 do print(sum(tree(i), i)) end
