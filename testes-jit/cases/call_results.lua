-- RETURN with no upvalues to close (RETURN__simple, __2, __3): every number of
-- results against every number wanted, of functions with fixed and with
-- variable arguments, open results, results that overlap their target,
-- calls from C, from a metamethod, in a coroutine, and with a return hook.
local function P (...) print(select("#", ...), ...) end
local two = function (a, b) return b, a end
local three = function (a, b) return b, a, "z" end
local five = function (a) return a, nil, a + 1, "x", a end
local va = function (...) return ... end
local va2 = function (a, ...) return a, ... end
local vfix = function (...) return 1, 2, (...) end
local open = function (...) return 0, va(...) end
local none = function (...) if ... then return 1, 2 end return end
for i = 1, 3 do
  for _, f in ipairs{two, three, five, va, va2, vfix, open, none} do
    f(i, 7)
    local a = f(i, 7); P(a)
    local a, b = f(i, 7); P(a, b)
    local a, b, c = f(i, 7); P(a, b, c)
    local a, b, c, d, e, g, h, j = f(i, 7); P(a, b, c, d, e, g, h, j)
    P(f(i, 7))
    P(f(i, 7), f(8))
    P((f(i)))
    local t = {f(i, 7)}; P(#t, t[1], t[2])
    P(pcall(f, i, 7))
    P(coroutine.wrap(f)(i, 7))
    if i == 2 then P(f(f(f(i, 7)))) end
  end
end
-- slots above the results are nil, not what was there
local function deep (n) local a, b, c, d, e, f = n, n, n, n, n, n
  return a, b end
for i = 1, 50 do
  deep(i)
  local a, b, c, d, e = deep(i)
  assert(a == i and b == i and c == nil and d == nil and e == nil)
end
-- in a loop, exchanged, and through a tail call
local function swap (a, b) return b, a end
local function via (a, b) return swap(b, a) end
local x, y = 1, 2
for i = 1, 101 do x, y = swap(x, y); x, y = via(x, y) end
print(x, y)
-- frames below a function with variable arguments
local function count (n, ...)
  if n == 0 then return select("#", ...), ... end
  return (count(n - 1, n, ...)), n
end
print(count(0)); print(count(1)); print(count(20))
-- metamethods take the first; closed variables go the other way
local M = {}
M.__index = function (_, k) return k, k end
M.__add = function (a, b) return 5, 6 end
M.__close = function () end
local o = setmetatable({}, M)
for i = 1, 5 do P(o.x, o + 1) end
local function closed (...) local c <close> = o; return 1, ... end
for i = 1, 5 do P(closed(i, 2)); local a, b, c, d = closed(i); P(a, b, c, d) end
-- the return hook sees each once, with its frame
local n = 0
for i = 1, 5 do P(va(i, 2)) end
debug.sethook(function ()
  local f = debug.getinfo(2, "fr")
  if f.func == va2 or f.func == two then n = n + f.ntransfer end
end, "r")
for i = 1, 5 do local a, b, c = va2(i, 2); local d, e = two(a, b) end
debug.sethook()
print(n)
