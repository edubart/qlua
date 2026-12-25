-- Tail calls with 0 to 5 arguments (TAILCALL__1 to __4 and the general one) of
-- functions with fewer, as many and more parameters, variable ones, '__call',
-- C functions; the stack grows (point t1.tailn.stack); traceback and hooks.
local function P (...) print(select("#", ...), ...) end
local callees = {
  function () return "p0" end,
  function (a) return "p1", a end,
  function (a, b) return "p2", a, b end,
  function (a, b, c) return "p3", a, b, c end,
  function (a, b, c, d) local x, y; return "p4", a, b, c, d, x, y end,
  function (a, b, c, d, e) local x; return "p5", a, b, c, d, e, x end,
  function (...) return "va", ... end,
  function (a, ...) local x = select("#", ...); return "va1", a, x, ... end,
  setmetatable({}, {__call = function (self, a, b) return "call", a, b, self ~= nil end}),
  select, tostring, rawequal,
}
local f
local callers = {
  function (a, b, c, d, e) return f() end,
  function (a, b, c, d, e) return f(a) end,
  function (a, b, c, d, e) return f(b, a) end,
  function (a, b, c, d, e) return f(c, b, a) end,
  function (a, b, c, d, e) return f(d, c, b, a) end,
  function (a, b, c, d, e) return f(e, d, c, b, a) end,
  function (...) return f(...) end,
  function (a, ...) local x, y = ...; return f(a, y) end,
  function (a, b, c) local g = function () a = a + 1; return a end; g(); return f(a, g) end,
}
for r = 1, 3 do
  for i, c in ipairs(callees) do
    for j, g in ipairs(callers) do
      f = c
      local t = table.pack(pcall(g, 1, 2, 3, 4, 5))
      for k = 1, t.n do if type(t[k]) == "function" then t[k] = t[k]() end end
      if t[1] then P(i, j, table.unpack(t, 1, t.n)) else print(i, j, (t[2]:gsub("^.-:%d+: ", ""))) end
    end
  end
end
-- methods, and a loop of tail calls that needs no stack
local C = {} C.__index = C
function C:down (n) if n == 0 then return self.v end return self:up(n - 1, n) end
function C:up (n, m) self.v = self.v + m; return self:down(n) end
print(setmetatable({v = 0}, C):down(100000))
-- a frame larger than the rest of the stack, at any depth
local names, sum = {}, {}
for i = 1, 190 do names[i] = "v" .. i; sum[i] = "v" .. i end
local big = load("local a, b = ... local " .. table.concat(names, ",") ..
  " = " .. string.rep("a,", 189) .. "b return " .. table.concat(sum, "+"))
local big2 = load("return function (a, b, c) local " .. table.concat(names, ",") ..
  " = " .. string.rep("a,", 189) .. "b return " .. table.concat(sum, "+") .. " end")()
local function t0 () return big2() end
local function t2 (a, b) return big2(a, b) end
local function t3 (a, b) return big2(a, b, a) end
-- (without '...' regions make room for several calls)
local function deep (n, g, ...) if n == 0 then return g(1, 2) end return (deep(n - 1, g)) + 1 end
local total = 0
for r = 1, 4 do
  for n = 1, 260, 3 do
    total = total + coroutine.wrap(deep)(n, t2) + coroutine.wrap(deep)(n, t3)
    assert(not pcall(coroutine.wrap(deep), n, t0))
  end
end
print(total, big(1, 2))
collectgarbage("stop")  -- (what the stack takes, call by call)
for n = 1, 60 do
  local r = {}
  for r1, g in ipairs{t0, t2, t3} do
    local co = coroutine.create(deep)
    local b = collectgarbage("count")
    coroutine.resume(co, n, g)
    r[r1] = r1 > 1 and math.tointeger((collectgarbage("count") - b) * 1024) or 0
  end
  print(n, table.unpack(r))
end
collectgarbage("restart")
-- traceback, and hooks set in a callee
local function err (x) error("E" .. x) end
local function te (x) return err(x) end
for i = 1, 3 do
  print(select(2, xpcall(te, function (m) return (debug.traceback(m, 2):gsub("%[C%]: in %?", "")) end, i)))
end
local log = {}
local function hook (e, l) log[#log + 1] = e .. " " .. tostring(l) end
local function callee (x)
  if x == 1 then debug.sethook(hook, "crl") end
  local y = x + 1
  return y
end
local function tc (x) return callee(x) end
for i = 1, 3 do
  local v = tc(i)
  debug.sethook()
  print(v, #log, table.concat(log, ","))
end
