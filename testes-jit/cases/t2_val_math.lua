-- Library functions of numbers in the value compiler: every row of 'vlib', results
-- that are refused, and functions, keys and tables that change after the compilation.
local show = function (...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = math.type(t[i]) and ("%s %.17g"):format(math.type(t[i]), t[i]) or tostring(t[i]) end
  print(table.concat(t, " | "))
end

local function one (F, n)  -- of one float
  local s, t, u, v, w = 0.0, 0.0, 0, 0, 0.0
  for i = 1, n do
    local x = F[i]
    s = s + math.sin(x) + math.cos(x) * math.exp(-x) + math.atan(x)
    t = t + math.sqrt(math.abs(x)) + math.log(math.abs(x) + 1.5) + math.deg(x) - math.rad(x)
    u = u + math.floor(x)
    v = v + math.ceil(x)
    w = w + math.asin(1 / (2 + math.abs(x))) + math.acos(1 / (3 + math.abs(x))) + math.tan(x * 0.01)
  end
  return s, t, u, v, w
end

local function two (F, n)  -- of two, and the operators
  local s, t, u = 0.0, 0.0, 1.5
  for i = 1, n do
    local x = F[i]
    s = s + math.max(x, u) - math.min(x, 0.25) + math.atan(x, u) + math.log(u + 2.0, 2.0)
    t = t + x % 3.25 + x // 0.75 + (x * x) ^ 0.3 + x % -2.5
    u = math.max(math.min(u + x, 9.5), 0.5, x)
  end
  return s, t, u
end

local function int (n, a, b)
  local s, t = 0, 0
  for i = 1, n do
    s = s + math.max(i, a) - math.min(i, b, 7) + math.abs(a - i)
    t = t + math.floor(i) + math.ceil(i) + math.tointeger(i) + tonumber(i)
  end
  return s, t
end

local function F (n) local t = {} for i = 1, n do t[i] = (i * 7 % 23) * 0.375 - 3.1 end return t end
local A = F(40)
for _ = 1, 4 do
  show(one(A, 40)); show(two(A, 40)); show(int(40, 11, 23))
end
-- numbers without an integer, NaN, zeros and the order of max and min
local B = F(40)
for k, x in ipairs{1/0, -1/0, 0/0, -0.0, 0.0, 2.0 ^ 63, -2.0 ^ 63, 1e300} do
  B[k * 4] = x
  show(select(3, pcall(one, B, 40))); show(select(3, pcall(two, B, 40)))
  B[k * 4] = 1.5
end
show(int(40, math.mininteger, math.maxinteger))
show(pcall(int, 40, 2.5, "3")); show(int(40, 2.5, 3))

-- the same loop with other functions, a key that is gone, a larger table
local function floor (n)
  local s = 0
  for i = 1, n do s = s + math.floor(i * 0.75) end
  return s
end
local mfloor, smath = math.floor, math
for _ = 1, 4 do show(floor(50)) end
math.floor = math.ceil; show(floor(50)); show(floor(50))
math.floor = function (x) return x end; show(floor(50))
math.floor = nil; show((pcall(floor, 50)))
math.floor = mfloor; show(floor(50))

-- a field of a table too large for a layout number, whose node another key gets
local function big (T, n)
  local s = 0
  for i = 1, n do s = s + T.key * i end
  return s
end
local function make (first, last)
  local T = {key = 3}
  for i = first, last do T["f" .. i] = 5 end
  return T
end
local T = make(1, 200)
for _ = 1, 4 do show(big(T, 30)) end
for k = 1, 40 do  -- the same size, 'key' elsewhere
  local U = make(k * 1000, k * 1000 + 199); show(big(U, 30))
end
show(big(make(1, 60), 30)); show(big({key = 7}, 30))
T.key = 2.5; show(big(T, 30)); T.key = nil; show((pcall(big, T, 30)))
