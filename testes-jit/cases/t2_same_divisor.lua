-- divisors in upvalues: constants for a region, until they change
local floor = math.floor
local size, base, two, neg = 1000, 7, 64, -3
local function split (n, t)
  for i = 1, 6 do
    t[i] = n % size + n // base + floor(n / base) + n % two + n // two +
           floor(n / two) + n % neg + n // neg
    n = n + n // size
  end
  return n
end
local function hash (i) return i % size + 1 end
local function run (times)
  local t, s = {}, 0
  for i = 1, times do
    s = s + split(i * 12345678 - 200000000, t) % 1000003 + t[1] + t[6]
    for j = i, i + 3 do s = s + hash(j) end
  end
  return s
end
print(run(2000))
size = 999; print(run(2000))
base = 8; print(run(2000))
two = 128; print(run(2000))
size, base, two = 1, -1, 3; print(run(2000))
size, two = 2^53 // 1 | 0, 1; print(run(2000))
base = 2.5; print(run(200))
size = 0; print(pcall(run, 200))
size = 10; print(run(2000))
