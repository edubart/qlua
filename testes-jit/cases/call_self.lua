-- self calls (CALL__self, CALL__intr1self): a CALL whose function value
-- is the running closure skips the callee's Proto checks and jumps to its
-- own pc 0.  Boundaries: another closure of the same prototype, the
-- recursion variable rebound mid-recursion (to a C function, to another
-- Lua function, to a callable table), fewer arguments than parameters (no
-- self variant), vararg self calls, deep recursion that grows the stack
-- and the CallInfo list, errors and tracebacks through self frames,
-- wanted results other than one; run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

case("self.fib", function(it)
  local function fib(n) if n < 2 then return n end return fib(n-1) + fib(n-2) end
  return fib(15 + it % 3)
end)

case("self.other_closure", function(it)
  local function mk(k)
    local f
    f = function(n, g) if n == 0 then return k end return g(n - 1, f) + k end
    return f
  end
  local a, b = mk(1), mk(10)
  return a(6, b), b(5, a), a(3, a)
end)

case("self.rebound", function(it)
  local f
  local count = 0
  f = function(n)
    count = count + 1
    if n == 3 then f = (it % 3 == 0) and math.abs or (it % 3 == 1)
         and function(x) return -x end
         or setmetatable({}, {__call = function(_, x) return x * 100 end}) end
    if n <= 0 then return 0 end
    return f(n - 1) + 1
  end
  local r = f(6)
  return r, count
end)

case("self.fewer_args", function(it)
  local function g(a, b, c)
    if a == 0 then return tostring(b) .. tostring(c) end
    return g(a - 1) .. g(a - 1, it)
  end
  return g(3, 1, 2)
end)

case("self.more_args_results", function(it)
  local function h(n, x, y)
    if n == 0 then return x, y end
    local p, q = h(n - 1, x + 1, y, n, n)   -- extra arguments, two results
    local r = h(n - 1, p, q)                -- one result
    h(n - 1, r, q)                          -- no result
    return r, q
  end
  return h(4, it, "y")
end)

case("self.vararg", function(it)
  local function v(n, ...)
    if n == 0 then return select("#", ...), ... end
    return v(n - 1, n, ...)
  end
  local function w(n, ...)
    if n == 0 then return ... end
    local a, b = w(n - 1, it, ...)
    return a, b, n
  end
  return v(5, "a"), w(4)
end)

case("self.deep", function(it)
  local function d(n) if n == 0 then return 0 end return d(n - 1) + 1 end
  local function e(n, a, b, c, d1, e1, f1, g1, h1)
    local x1, x2, x3, x4, x5, x6, x7, x8 = n, n, n, n, n, n, n, n
    if n == 0 then return x1 + x8 end
    return e(n - 1, x1, x2, x3, x4, x5, x6, x7, x8) + 1
  end
  return d(5000 + it), e(3000)
end)

case("self.overflow", function(it)
  if it % 20 ~= 1 then return "skip" end
  local function inf(n) return inf(n + 1) + 1 end
  local ok, msg = pcall(inf, 1)
  return ok, (string.gsub(tostring(msg), "^.-:%d+: ", ""))
end)

case("self.error_traceback", function(it)
  local function r(n)
    if n == 0 then error("bottom " .. it) end
    local v = r(n - 1)
    return v
  end
  local ok, tb = xpcall(r, debug.traceback, 4)
  local lines = 0
  for _ in string.gmatch(tb, "in upvalue 'r'") do lines = lines + 1 end
  for _ in string.gmatch(tb, "in local 'r'") do lines = lines + 1 end
  return ok, (string.match(tb, "bottom %d+")), lines
end)

case("self.coroutine", function(it)
  local function c(n)
    if n == 0 then return coroutine.yield(it) end
    return c(n - 1) + 1
  end
  local co = coroutine.wrap(function() return c(50) end)
  local y = co()
  return y, co(7)
end)
