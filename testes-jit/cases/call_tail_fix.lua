-- Written for TAILCALL__f1..f4 (removed in M18; the shapes stay as a
-- test): fixed B of 1 to 4, caller not vararg, nothing to
-- close): callees with fewer, exactly as many and more parameters than
-- the arguments (the prologue-skip boundary numparams == B - 1), vararg
-- callees, method tail calls, C and __call callees, non-callable values
-- (error messages), long tail loops (no stack growth), a callee that
-- sets a hook, and tracebacks; run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local function p0() return "p0" end
local function p1(a) return "p1" .. tostring(a) end
local function p2(a, b) return "p2" .. tostring(a) .. tostring(b) end
local function p3(a, b, c) return "p3" .. tostring(a) .. tostring(b) .. tostring(c) end
local function p4(a, b, c, d)
  return "p4" .. tostring(a) .. tostring(b) .. tostring(c) .. tostring(d)
end
local function pv(a, ...) return "pv" .. tostring(a) .. select("#", ...) end

case("tailfix.arity_grid", function(it)
  local r = {}
  local fs = {p0, p1, p2, p3, p4, pv}
  for _, f in ipairs(fs) do
    local function t0() return f() end
    local function t1() return f(it) end
    local function t2() return f(it, 2) end
    local function t3() return f(it, 2, 3) end
    r[#r + 1] = t0() .. "," .. t1() .. "," .. t2() .. "," .. t3()
  end
  return table.concat(r, "|")
end)

case("tailfix.method", function(it)
  local obj = {n = it}
  function obj:get(k) return self.n + (k or 0) end
  function obj:fwd(k) return self:get(k) end
  function obj:fwd0() return self:get() end
  return obj:fwd(5), obj:fwd0()
end)

case("tailfix.c_and_call", function(it)
  local callable = setmetatable({}, {__call = function(self, a, b)
    return (a or 0) + (b or 0) end})
  local function c1(x) return math.abs(x) end
  local function c2(s) return string.rep(s, 2) end
  local function c3(a) return callable(a, it) end
  local function c4(a) return callable(a) end
  local function c5(...) return select("#", ...) end
  local function c6(a, b) return c5(a, b, nil) end
  return c1(-it), c2("ab"), c3(3), c4(4), c6(1)
end)

case("tailfix.not_callable", function(it)
  local obj = {}
  local function n1() local f = nil return f(it) end
  local function n2() return obj:nomethod(it) end
  local function n3() local t = {} return t.x.y(it) end
  local function n4(v) return v(1, 2, 3) end
  local r = {}
  for _, f in ipairs{n1, n2, n3} do
    local ok, e = pcall(f)
    r[#r + 1] = tostring(ok) .. ":" .. tostring(e)
  end
  local ok, e = pcall(n4, 42)
  r[#r + 1] = tostring(ok) .. ":" .. tostring(e)
  return table.concat(r, "|")
end)

case("tailfix.loop", function(it)
  local function down(n, acc)
    if n == 0 then return acc end
    return down(n - 1, acc + n)
  end
  local function even(n) if n == 0 then return true end return odd_(n - 1) end
  function odd_(n) if n == 0 then return false end return even(n - 1) end
  local r1 = down(200000 + it, 0)
  local r2 = even(100001)
  odd_ = nil
  return r1, r2
end)

case("tailfix.hook_in_callee", function(it)
  local lines = 0
  local function g(x)
    debug.sethook(function() lines = lines + 1 end, "l")
    local y = x + 1
    return y
  end
  local function f(x) return g(x) end
  local r = f(it)
  debug.sethook()
  return r, lines > 0
end)

case("tailfix.traceback", function(it)
  local function inner(a, b)
    return (debug.traceback("tb", 1):gsub("\n%s*%[C%].*", ""))
  end
  local function mid(x) return inner(x, 1) end
  local s = mid(it)
  local info
  local function probe() info = debug.getinfo(1, "t") return info.istailcall end
  local function caller() return probe() end
  return s:find("tail calls", 1, true) ~= nil, caller()
end)
