-- decide: compiled 163, rejected 26; entries 4478; deopts 2477;
-- tier 2: several functions at one call: all of them are inlined, each entered
-- when the function is a closure of its Proto (point t2.call.isfn), learned from
-- failed guards or from the classes of the objects in an array; and the
-- call that has too many, or one that cannot be inlined.
local function add(x) return x + 1 end
local function mul(x) return x * 2.5 end
local function two(x, y) return y, x end
local cnt = 0
local function count(x) cnt = cnt + x; return cnt end
local function none() end
local function glob(x) return math.floor(x / 3) + select("#", x) * 0 end
local function flo(x) return math.floor(x / 3) end
local function var(...) return ... end
local function cube(x) return x * x * x end

local function run(fs, n)
  local s = 0
  for i = 1, n do
    local f = fs[i % #fs + 1]
    local a, b = f(i, s)
    s = s + (a or 0.5) - (b or 0)
  end
  return s
end
for _, fs in ipairs {{add}, {add, mul}, {add, mul, two}, {add, count, none, flo},
                     {add, mul, two, count, none}, {add, glob}, {add, var, mul},
                     {none, two}, {flo, cube}, {cube}} do
  print(#fs, run(fs, 200), run(fs, 201), cnt)
end
-- a function that is refused after another one was taken: the next version, for
-- another type, is made when that other one is there
local function late(f, g, n)
  local s, x = 0, 1
  for i = 1, n do
    if i == 100 then x = 1.5 elseif i == 200 then x = 2 end
    s = s + (i % 40 == 0 and g or f)(x) + x * 2
  end
  return s
end
for r = 1, 3 do print(late(add, var, 300), late(var, add, 300), late(mul, add, 300)) end

-- by a parameter, with one result, none, and as an argument
local function each(t, f) local s = 0 for i = 1, #t do s = s + f(t[i], i) end return s end
local function call(t, f) for i = 1, #t do f(t[i]) end end
local function arg(t, f, g) local s = 0 for i = 1, #t do s = s + g(f(t[i])) end return s end
local T = {} for i = 1, 60 do T[i] = i % 7 == 0 and i + 0.5 or i end
for r = 1, 30 do
  local f = ({add, mul, cube})[r % 3 + 1]
  local s = each(T, f)
  call(T, r % 2 == 0 and count or none)
  s = s + arg(T, f, r % 2 == 0 and add or mul)
  if r > 27 then print(r, s, cnt) end
end

-- methods of objects of several classes
local A, B, C = {}, {}, {}
A.__index, B.__index, C.__index = A, B, C
function A:area() return self.w * self.h end
function B:area() return 3.25 * self.r * self.r end
function C:area() self.n = self.n + 1; return self.n end
local function shapes(o, n)
  local s = 0
  for i = 1, n do s = s + o[(i - 1) % #o + 1]:area() end
  return s
end
local a, b, c = setmetatable({w = 2, h = 3}, A), setmetatable({r = 1.5}, B), setmetatable({n = 0}, C)
print(shapes({a, b}, 200), shapes({a, b, c}, 200), shapes({b, a}, 201))
C.area = A.area; c.w, c.h = 5, 7
print(shapes({a, b, c}, 200))
A.area = function(self) return self.w end  -- another closure, and Proto
print(shapes({a, b, c}, 200))

-- an error, and debug.traceback, inside of the second
local function bad(x) if x == 151 then error("bad " .. x) end return x end
print(pcall(run, {add, bad}, 200))
local function nilval(x) return x < 151 and x or x .. nil end
print(pcall(run, {add, mul, nilval}, 200))
print((select(2, xpcall(run, function(m) return (debug.traceback(m, 2):gsub("%[C%].*", "")) end, {add, nilval}, 200))))

-- closures that die while the code that has their Protos inlined lives on
for r = 1, 6 do
  local src = "local k = ... return function(x) return x + k end"
  local fs = {load(src)(r), add, load(src)(-r)}
  local s = run(fs, 100); fs = nil
  collectgarbage()
  print(r, s, run({add, load("return function(x) return x - 1 end")()}, 100))
end

-- one Proto, several closures: no dispatch, each with its upvalue
local fs = {} for i = 1, 5 do fs[i] = function(x) return x * i end end
print(run(fs, 200))

-- methods that are learned: the first objects have one class
local function mixed(n)
  local o = {} for i = 1, 24 do o[i] = ({a, a, a, a, a, a, a, b, c})[i % 9 + 1] end
  return shapes(o, n)
end
for r = 1, 4 do print(mixed(120 + r)) end
local D = setmetatable({}, A) D.__index = D  -- (inherited: the same closure)
print(shapes({a, setmetatable({w = 8}, D), b}, 200))
function D:area(...) return ... or self.w end  -- not inlined
print(shapes({a, a, a, a, a, setmetatable({w = 8}, D), b}, 200))

-- more methods than are remembered, in guesses that depend on others
local function class(m) local c = {m1 = m}; c.__index = c; return c end
local C = {class(function(s, a) return a + 1 end), class(function(s, a) return s.x + a end),
  class(function(s, a) return a * 2 end), class(function(s, a) return s.x * a end),
  class(function(s, a) return a - 1 end), class(function(s, a) return a // 2 end),
  class(function(s, a) return -a end), class(function(s, a) return a - s.x end)}
local O = {}
for i = 1, 8 do O[i] = setmetatable({x = i}, C[i]) end
local function many(n)
  local s = 0
  for i = 1, n do
    local o = O[i % (i < 40 and 1 or i < 80 and 2 or i < 120 and 3 or i < 160 and 4 or i < 200 and 5 or 8) + 1]
    s = s + o:m1(o:m1(2))
    s = s + o:m1(i) * 2 + o:m1(s)
    s = s + o:m1(s) + math.max(o:m1(1), o:m1(s))
    s = s % 99991
  end
  return s
end
for r = 1, 20 do print(many(100 * r)) end
