-- math.floor(n / c) of an integer and a constant is an integer division in
-- regions ('isfloordiv' in ljit_r_tr.c): the same values around multiples, for
-- both signs, at and beyond 2^53, through a function, as a tail call; the
-- quotient stays in its (dead) slot; constants known through variables.

local floor = math.floor
local function div (a, b) return math.floor(a / b) end
local function show (...) print(string.format(...)) end

local function sum (lo, hi, st)
  local a, b, c, d, e, f = 0, 0, 0, 0, 0, 0
  for i = lo, hi, st do
    a = a ~ (floor(i / 7) * 31 + i)
    b = b ~ (floor(i / 2) * 33 + i)
    c = c ~ (div(i, 146097) * 35 + i)
    d = d ~ (floor((i * 3 + 1) / 64) + (div(i - 1, 10) << 7))
    e = e ~ (floor(i / 1) + floor(i / 1000003))
    f = f ~ (floor(i / -7) + floor(i / 0.5) + i // 7 + i % 7)
  end
  return a, b, c, d, e, f
end
for _ = 1, 3 do
  print(sum(-300, 300, 1)); print(sum(-10^7 // 1 | 0, 10^7 // 1 | 0, 99991))
end

-- around multiples of the divisor just below 2^53, and beyond (rounded)
local function big (base, c)
  local h = 0
  for i = -130, 130 do
    local n = base + i
    h = h * 3 ~ floor(n / 3)
    h = h * 3 ~ floor(n / 9007199254740991)
    h = h * 3 ~ floor(n / 4503599627370496)
    h = h * 3 ~ floor(n / 9007199254740993)  -- (no float)
    h = h * 3 ~ div(n, 5)
    h = h * 3 ~ floor(n / c)
  end
  return h
end
for k = 50, 62 do
  for _ = 1, 2 do show("%d %x %x", k, big(1 << k, 7), big(-(1 << k), 7)) end
end
show("%x %x", big(math.maxinteger - 130, 11), big(math.mininteger + 130, 11))

-- one value for all: 10 and 2^60 mixed
local function mix (t)
  local h = 0
  for r = 1, 40 do for i = 1, #t do h = h * 5 ~ floor(t[i] / 10) end end
  return h
end
show("%x", mix{1, 9, 10, 11, -1, -9, -10, -11, 1 << 60, (1 << 60) + 5,
               (1 << 53) - 1, 1 << 53, (1 << 53) + 1, -(1 << 53) - 1, 0})

-- the divisor changes
local function digits (n)
  local s, d = 0, 10
  for i = 1, 60 do
    s = s * 3 ~ (floor(n / d) + n % d + n // d)
    if i % 20 == 0 then d = d * 10 end
  end
  return s
end
for i = 1, 5 do print(digits(123456 * i), digits(-98765 * i)) end

-- a floor that is another function, from the middle on
local function other (m, n)
  local s = 0
  for i = 1, n do s = s + m.floor(i / 4) end
  return s
end
local M = { floor = math.floor }
for _ = 1, 4 do print(other(M, 200)) end
M.floor = function (x) return x end
print(other(M, 201))

-- the quotient in the dead slot, as a metamethod sees it
local seen
local mt = { __add = function (a, b)
  local t = {}
  for i = 1, 30 do
    local n, v = debug.getlocal(2, i)
    if n == nil then break end
    if math.type(v) then t[#t + 1] = math.type(v) .. ":" .. tostring(v) end
  end
  seen = table.concat(t, " ")
  return 0
end }
local obj = setmetatable({}, mt)
collectgarbage("stop")
local function dead (n, o)
  local x = 0
  for i = 1, n do
    x = x + math.floor(i / 7)
    if i == n then x = x + (o + 1) end
  end
  return x
end
for _ = 1, 6 do dead(100, 0) end
dead(101, obj); print(seen)
