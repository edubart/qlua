-- tier 2: operators whose metamethod is a Lua function are inlined ('trymm'):
-- every shape of the instruction, and what takes the check at each away (points
-- t2.op.*): another metatable, event, function or type, and a number's metatable
local V, W = {}, {}
V.__index = V; W.__index = W
local function vec(x, y) return setmetatable({x = x, y = y}, V) end
local function X(a) return type(a) == "number" and a or a.x end
local function Y(a) return type(a) == "number" and a or a.y end
V.__add = function(a, b) return vec(X(a) + X(b), Y(a) + Y(b)) end
V.__sub = function(a, b) return vec(X(a) - X(b), Y(a) - Y(b)) end
V.__mul = function(a, b) return vec(X(a) * X(b), Y(a) * Y(b)) end
V.__div = function(a, b) return vec(X(a) / X(b), Y(a) / Y(b)) end
V.__mod = function(a, b) return vec(X(a) % X(b), Y(a) % Y(b)) end
V.__pow = function(a, b) return vec(X(a) ^ X(b), Y(a) ^ Y(b)) end
V.__idiv = function(a, b) return vec(X(a) // X(b), Y(a) // Y(b)) end
V.__band = function(a, b) return vec(X(a) & X(b), Y(a) & Y(b)) end
V.__shl = function(a, b) return vec(X(a) << X(b), Y(a) << Y(b)) end
V.__unm = function(a) return vec(-a.x, -a.y) end
local function shapes(n)
  local p, q = vec(3, 4), vec(5, 7)
  local s, t = 0, 0
  for i = 1, n do
    local a = 2 - p   s = s + a.x t = t + a.y
    a = p - 2         s = s + a.x t = t + a.y
    a = 2.5 * p       s = s + a.x t = t + a.y
    a = p * 2.5       s = s + a.x t = t + a.y
    a = i - p         s = s + a.x t = t + a.y
    a = p - i         s = s + a.x t = t + a.y
    a = p / q         s = s + a.x t = t + a.y
    a = 7 % p         s = s + a.x t = t + a.y
    a = 2 ^ p         s = s + a.x t = t + a.y
    a = 100 // q      s = s + a.x t = t + a.y
    a = 6 & p         s = s + a.x t = t + a.y
    a = 1 << p        s = s + a.x t = t + a.y
    a = p << 1        s = s + a.x t = t + a.y
    a = -(p + q) * 2  s = s + a.x t = t + a.y
  end
  return s, t
end
print(shapes(20)) print(shapes(300))
-- the operand changes: other class, no metatable, a number, a string
W.__add = function(a, b) return vec(1000, 1) end
local big = {__add = function(a, b) return vec(7, 7) end}  -- (other size)
for i = 1, 9 do big["k" .. i] = i end
local other = {__sub = function() return vec(-1, 0) end, __index = V}  -- (no __add)
local cobj = setmetatable({x = 1, y = 1}, {__add = math.max})
local function mix(o, n)
  local s = 0
  for i = 1, n do
    local r = o[i % #o + 1] + 1
    s = s * 3 % 1009 + X(r)
  end
  return s
end
local a, b = vec(1, 2), setmetatable({x = 5, y = 5}, W)
print(mix({a}, 100), mix({a, b}, 100), mix({a, a, a, 4}, 100), mix({a, setmetatable({}, big)}, 100))
for _, o in ipairs {{a, {}}, {a, "x"}, {a, setmetatable({}, other)}, {a, setmetatable({}, {})}, {a, cobj}, {a, true}} do
  print(mix({a}, 50), pcall(mix, o, 100))
end
-- a metamethod replaced, removed and put back while a loop runs
local function change(n)
  local p, s, old = vec(1, 2), 0, V.__add
  for i = 1, n do
    if i == n // 2 then V.__add = function() return vec(100, 0) end end
    if i == n // 2 + 20 then V.__add = old end
    s = s + (p + p).x
  end
  return s
end
print(change(200), change(200))
local old = V.__add
V.__add = nil print(pcall(change, 100)) V.__add = old
V.__add = setmetatable({}, {__call = function(_, a, b) return vec(9, 9) end}) print(change(40)) V.__add = old
-- numbers get a metatable with the same event
local hits = 0
local function num(n) local p, s = vec(1, 2), 0 for i = 1, n do s = s + (2 * p).x + (i * p).x end return s end
print(num(200))
debug.setmetatable(0, {__mul = function() hits = hits + 1 return vec(100, 100) end})
print(num(10), hits)
debug.setmetatable(0, nil) print(num(10), hits)
-- results: none, nil, more than one, an operand, through a tail call
local R = {}
local kinds = {function() end, function() return nil end, function(a) return a, 1 end,
  function(a, b) return 5, 6 end, function(a, b) return rawequal(a, b) end,
  function(a, b) local x = a.n return x, 3 end}
for k, f in ipairs(kinds) do
  R.__add = f
  local o, c = setmetatable({n = 2}, R), {}
  for i = 1, 100 do local r = o + o; c[tostring(r == o or r)] = true end
  local t = {} for x in pairs(c) do t[#t + 1] = x end
  print(k, table.concat(t, " "))
end
-- an error inside, with its traceback
V.__add = function(a, b) local c = vec(a.x, 1) if a.x > 150 then error("boom") end return c end
local function e(n) for i = 1, n do local r = vec(i, 0) + 1 end end
print((select(2, xpcall(e, debug.traceback, 200)):gsub("0x%x+", "")))
V.__add = function(a, b) return vec(a.x, b.x.y) end
print(pcall(function() for i = 1, 100 do local r = vec(i, 0) + 1 end end))
-- a yield inside
V.__add = function(a, b) if a.x % 40 == 0 then coroutine.yield(a.x) end return vec(a.x + b, 0) end
local co = coroutine.wrap(function() local s = 0 for i = 1, 200 do s = s + (vec(i, 0) + i).x end return "end", s end)
repeat local r, s = co() print(r, s) until r == "end"
-- deep: the operator calls itself
V.__add = function(a, b) if b == 0 then return a end return vec(a.x + 1, 0) + (b - 1) end
local s = 0 for i = 1, 60 do s = s + (vec(i, 0) + i % 9).x end print(s)
