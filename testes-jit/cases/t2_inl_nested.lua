-- regions: a call inside an inlined callee is inlined too, also when the
-- frame of the function that has the loop is small: the region's frame
-- grows by the callee's before the callee's own calls are looked at.
-- (If the inner call stayed a call, the outer one would too.)
-- decide: inlined: compiled 4, entries 4
local function add (a, b) return a + b end
local function twice (x) return add(x, x) + 1 end
local function run (n)
  local s = 0
  for i = 1, n do s = s + twice(i) end
  return s
end
print(run(100), run(100))
-- three deep, and the innermost needs the widest frame
local function wide (a, b)
  local c, d = a * 2, b * 3
  local e, f = c - d, c + d
  return e * f - (a + (b + (c + (d + (e + f)))))
end
local function mid (x) return wide(x, 1) + 1 end
local function top (x) return mid(x + 1) + 1 end
local function run3 (n)
  local s = 0
  for i = 1, n do s = s + top(i) end
  return s
end
print(run3(100), run3(100))
