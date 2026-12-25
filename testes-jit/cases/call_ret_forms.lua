-- the forms of OP_RETURN: with something to close or not (k), of a function with
-- '...' (C), for 0 to 9 results where the caller wants fewer, more or all; the
-- same called from C; tail calls that close upvalues, and of C functions
local setmetatable, select, floor = setmetatable, select, math.floor
local log = {}
local function note(...) log[#log + 1] = table.concat({select("#", ...), ...}, " ") end

local fs = {
  -- k: a captured parameter, whose closure is made on one way only
  function(x) if x % 3 == 0 then return function() x = x + 1 return x end end return x end,
  function(x) if x % 3 == 0 then log.f = function() return x end end end,
  function(x) local y = x if x % 2 == 0 then log.f = function() y = y + 1 return y end end return y, x end,
  function(x) if x % 5 == 0 then local c <close> = setmetatable({}, {__close = function() log.n = x end}) return x end return -x end,
  function(x) if x % 5 == 0 then local c <close> = setmetatable({}, {__close = function() log.n = x end}) return end end,
  function(...) return ... end, function(...) return (...) end,
  function(...) local a, b = ... return a end, function(...) return 1, 2, ... end,
  function(...) end, function(x, ...) return select("#", ...) + x end,
  function(x) return 1, 2, 3, 4, 5, 6, 7, 8, x end, function(x) return 1, 2, 3, 4, 5, 6, 7, x end,
  function(x) return x end, function() end, function(x) return x, nil end,
  function(x) return x, 1, nil end,
  -- tail calls: a closure over a local of the function that goes away
  function(x) local g = function(h, n) return n > 0 and h(h, n - 1) or x end return g(g, 2) end,
  function(x) local y = x; log.f = function() y = y + 1 return y end return note(y) end,
  function(x) local y = x; log.f = function() y = y + 1 return y end return floor(y + 0.5) end,
  function(...) return select(2, 9, ...) end, function(...) return floor((...)) end,
  function() return note() end, function(...) return table.unpack({...}, 1, 4) end,
  function(x) return setmetatable({x}, nil)[1] end, function(x) return tostring(x) end,
}
local function val(v) if type(v) == "function" then return v() end return v end
local function all(...) local s = select("#", ...) .. ":" for i = 1, select("#", ...) do s = s .. tostring(val((select(i, ...)))) .. "," end return s end
for i, f in ipairs(fs) do
  local s = 0
  for x = 1, 90 do
    f(x)
    local a = f(x)
    local b, c, d = f(x, 7)
    a, b, c = val(a), val(b), val(c)
    s = s + (a or 1) + (b or 2) * 3 + (c or 3) * 5 + (d or 4) * 7
    if log.f then s = s + log.f() log.f = nil end
  end
  print(i, s, log.n, all(f(15, 16)), all(f(4)), all(pcall(f, 15)), all(pcall(f, 7, nil)))
end
print(#log, log[1], log[#log])

-- the closures keep their own variables
local t = {}
for i = 1, 60 do t[i] = fs[1](i * 3) end
local s = 0
for k = 1, 3 do for i = 1, 60 do s = s + t[i]() * i end end
print(s)

-- from a coroutine that yields in between, also in a tail call
local function gen(x) local y = x; local f = function() y = y + 1 return y end
  coroutine.yield(f()) return coroutine.yield(f() * 2) end
for i = 1, 40 do
  local co = coroutine.wrap(gen)
  s = s + co(i) + co() * 3 + #{co(i, 2, 3)}
end
print(s)
