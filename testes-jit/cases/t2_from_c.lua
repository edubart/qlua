<<<<<<< HEAD
-- Functions that only C calls enter their region: pcall, comparators of
-- sort, gsub callbacks, coroutines, metamethods.  With missing and extra
-- arguments, errors in the region, other types later, a loop at pc 0, and
-- a hook set by the function.
-- decide: compiled 15,
=======
-- Functions that only C calls enter their region: xpcall (pcall is inlined),
-- comparators of sort, gsub callbacks, coroutines, metamethods.  With missing
-- and extra arguments, errors in the region, other types later, a loop at pc 0,
-- and a hook set by the function.
-- decide: compiled 14,
>>>>>>> origin/jit-next
local function sum3 (a, b, c) return a * 2 + b * 3 + (c or 1) end
local s = 0
for i = 1, 300 do
  local _, v = xpcall(sum3, print, i, 2)
  local _, w = xpcall(sum3, print, i, 2, 3, 4, 5)
  s = s + v + w
end
print(s)
print(pcall(sum3, 1.5, 2), pcall(sum3, "3", 2), pcall(sum3, 1))
print(select(2, pcall(sum3, {}, 2)))
print(pcall(sum3, 1, 2, 3))

local function less (a, b)
  if a.k ~= b.k then return a.k < b.k end
  return a.n < b.n
end
local seed = 7
local t = {}
for i = 1, 200 do
  seed = (seed * 1103515245 + 12345) % 2147483648
  t[i] = {k = seed // 65536 % 20, n = i}
end
table.sort(t, less)
for i = 2, #t do assert(less(t[i - 1], t[i])) end
print(t[1].k, t[1].n, t[200].k, t[200].n)

local n = 0
print((("a1b22c333"):rep(20):gsub("%d+", function (d)
  n = n + #d
  if n % 2 == 0 then return "<" .. d .. ">" end
end)), n)

-- the loop's head is the first instruction
local up = 0
local function spin () while up % 10 ~= 0 do up = up + 1 end up = up + 1 end
for i = 1, 100 do xpcall(spin, print) end
print(up)

-- a coroutine per call, which yields in the function
local function gen (a, b)
  local x = coroutine.yield(a + b)
  return x * a
end
s = 0
for i = 1, 100 do
  local f = coroutine.wrap(gen)
  s = s + f(i, 1) + f(2)
end
print(s)

local V = setmetatable({}, {__concat = function (a, b)
  local r = 0
  for i = 1, 5 do r = r + i end
  return r + #b
end})
for i = 1, 100 do s = s + (V .. "abc" .. "") end
print(s)

-- hooks: the call hook runs once per call
local calls = 0
local function hooked (a) local x = a + 1; return x end
for i = 1, 100 do pcall(hooked, i) end
debug.sethook(function ()
  if debug.getinfo(2, "f").func == hooked then calls = calls + 1 end
end, "c")
for i = 1, 5 do pcall(hooked, i) end
debug.sethook()
print(calls, pcall(hooked, 1))
