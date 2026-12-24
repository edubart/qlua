-- arrays in upvalues of the function that runs: their floats are checked once
-- per loop, as those of arrays in its locals are
-- decide: deopts 29;
local N = 40
local function A(n, x) local t = {} for i = 1, n do t[i] = i * x end return t end
local a, b, c = A(N, 0.5), A(N, 0.25), A(N, 0.0)
local function nest (m)  -- loaded in every turn
  local s = 0.0
  for j = 1, m do
    for i = 1, N do c[i] = c[i] * 0.5 + a[i] * b[i] end
    s = s + c[j]
  end
  return s
end
local function F (x, y, n) local s = 0.0 for i = 1, n do s = s + x[i] * y[i] end return s end
local function args (m) local s = 0.0 for j = 1, m do s = s + F(a, b, N) end return s end
-- the loop itself puts another table there, by itself or in a function
local other = A(N, 2.0)
local function swap () a, other = other, a end
local function sets (m, at)
  local s = 0.0
  for j = 1, m do
    for i = 1, N do
      s = s + a[i] * 0.5
      if i == at then swap() end
      s = s + a[i]
    end
  end
  return s
end
local function gone (m, at)  -- ... or no table (the store of a number has no bridge)
  local s = 0.0
  for j = 1, m do
    for i = 1, N do s = s + a[i] * 0.5 if i == at then a = 0 end end
  end
  return s
end
local function some (m)  -- only some turns load it
  local s = 0.0
  for j = 1, m do for i = 1, N do if i % 3 == 0 then s = s + b[i] end end end
  return s
end
for k = 1, 40 do
  local r, s, t, u = nest(5), args(5), sets(3, k % 50), some(5)
  if k % 10 == 0 then print(k, r, s, t, u) end
end
for k = 1, 40 do
  local t, r = a, {pcall(gone, 3, k > 30 and k - 25 or 0)}
  a = t
  if k % 5 == 0 then print(k, r[1], r[2]) end
end
b[7] = 3; print(nest(5), args(5), some(5))         -- an integer
b = A(N, 0.75); print(nest(5), args(5), some(5))   -- another table
b[N] = nil; print(pcall(nest, 5)); print(pcall(args, 5))  -- a hole
b = nil; print(pcall(nest, 5)); print(pcall(args, 5))
b = setmetatable({}, {__index = function (t, i) return i * 1.5 end})
print(nest(5), args(5), some(5))
