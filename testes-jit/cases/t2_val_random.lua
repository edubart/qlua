-- math.random and math.fmod in the value compiler: every form, limits that change
-- or are wrong, divisors that are refused, and the sign of NaN and zero.
math.randomseed(42, 7)
local random, fmod = math.random, math.fmod
local function f (n, m)
  local s, t, u = 0.0, 0, 0
  for i = 1, n do
    s = s + math.random()
    t = t + math.random(100) + math.random(-5, 7) * i
    u = u ~ math.random(m) + math.random(i, i + m)
  end
  return s, t, u
end
local function g(n, x)
  local s, k = 0.0, 0
  for i = 1, n do
    s = s + math.fmod(x + i, 3.5) + math.fmod(-i, 2.25) + math.fmod(x, 3)
    if math.random() < 0.5 then k = k + 1 end
    math.random(3)
  end
  return s, k
end
for k = 1, 5 do print(f(200, 10 ^ k // 1 | 0)); print(g(200, k * 1.25)) end
print(pcall(f, 10, 0)); print(pcall(f, 10, -3)); print(f(20, 1)); print(f(20, math.maxinteger - 30))
for k = 1, 3 do print(random(math.mininteger, math.maxinteger)) end
local function h(n, lo, up) local s = 0 for i = 1, n do s = s + math.random(lo, up) end return s end
for k = 1, 4 do print(h(100, 3, 9)) end
print(h(100, 5, 5)); print(pcall(h, 100, 5, 4)); print(h(100, math.mininteger, math.maxinteger))
print(pcall(h, 100, math.maxinteger, math.mininteger)); print(h(100, 2, 9))
local function sg(x) return x ~= x and "nan" .. (string.format("%f", x):sub(1,1)) or string.format("%.17g", x) end
local function f (A, B, n)
  local out = {}
  for i = 1, n do
    out[i] = math.fmod(A[i], B[i])
  end
  return out
end
local function g(n, a, b, c)
  local s, t, u = 0, 0, 0
  for i = 1, n do
    s = s + math.fmod(a - i, 7) + math.fmod(i, b)
    t = t * 3 + math.fmod(a, i) + math.fmod(b, c)
    u = u + math.fmod(-i * 5, -3)
  end
  return s, t, u
end
local A, B = {}, {}
local v = {0.0, -0.0, 1.5, -1.5, 1/0, -1/0, 0/0, -(0/0), 1e300, 1e-300, 7.25, 3.0, -3.0, 2^53}
for _, x in ipairs(v) do for _, y in ipairs(v) do A[#A+1] = x; B[#B+1] = y end end
for k = 1, 3 do
local o = f(A, B, #A)
for i = 1, #o do o[i] = sg(o[i]) end
print(table.concat(o, " "))
end
for k = 1, 5 do print(g(50, 20 * k, 7, k + 1)) end
print(g(50, 20, 7, math.maxinteger), g(50, math.mininteger, math.mininteger, -5))
print(pcall(g, 50, 20, 7, 0)); print(pcall(g, 50, 20, 7, -1)); print(pcall(g, 50, 20, 0, 1))
local function h(n, x) local s = 0 for i = 1, n do s = s + math.fmod(x, i * 0.5) end return s end
for k = 1, 4 do print(h(50, k * 17.3)) end; print(h(50, -5.5))
