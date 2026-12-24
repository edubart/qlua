-- What costs only where it is needed: 'error' that is read and not called, an
-- inner loop without turns, a function stored over one in an ordinary object
-- (in a class it is a change that all see).
-- decide: compiled 21, rejected 0;
local function run (f, i) return f == error and i or i + 1 end
local function value (n)
  local s = 0
  for i = 1, n do
    local h = i % 2 == 0 and run or error
    s = s + run(h, i)
    if s < 0 then error("negative " .. s) end
  end
  return s
end

local function one (x) return x + 1 end
local function two (x) return x + 2 end
local function put (n)
  local o, s = {cb = one, n = 0}, 0
  for i = 1, n do
    o.cb = i % 3 == 0 and one or two
    s = s + o.cb(i); o.n = o.n + 1
  end
  return s, o.n
end

local function g (x) if x > 100 then return x - 100 end return x + 1 end
local function h (x) return g(x) + g(x + 3) end
local function w (x, y) return (h(x) + h(y) + h(x + y)) % 1000 end
local function inner (n, m)
  local s = 0
  for i = 1, n do
    s = w(s, i); s = w(s, s); s = w(i, s); s = w(s, 1); s = w(s, 2)
    for j = 1, m do s = w(s, j); s = w(j, s); s = w(s, j + 1); s = w(s, j + 2) end
  end
  return s
end

local function ends (x) local a, e = x, error end  -- the last thing it does
local function reads (n) for i = 1, n do ends(i) end return n end

for k = 1, 60 do value(20); put(20); inner(20, 0); reads(20) end
print(value(300), put(300), reads(300)); print(inner(300, 0), inner(30, 9))

local C = {}; C.__index = C
function C.m (o) return 1 end
local function other (o) return 10 end
local function class (n, at)
  local o, s = setmetatable({}, C), 0
  for i = 1, n do
    if i == at then C.m = other end
    s = s + o:m()
  end
  return s
end
for k = 1, 60 do class(20) end
print(class(100, 40), class(100))
