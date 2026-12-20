-- added: tail calls to C functions and __call, multiple results, closures in loops
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("tail.cfunc", function(i) local function f(x) return math.max(x, 3) end; return f(i) end)
case("tail.callmm", function(i) local c = setmetatable({}, {__call = function(_, a, b) return a, b end})
  local function f(x) return c(x, "b") end; return f(i) end)
case("tail.vararg", function(i) local function g(...) return select("#", ...) end
  local function f(...) return g(...) end; return f(i, nil, nil) end)
case("multret.adjust", function() local function m() return 1, 2, 3 end
  local a, b, c, d = m(); local x, y = (m()); return a, b, c, d, x, y, #{m(), m(), m()} end)
case("upv.while_closures", function() local fs, i = {}, 0
  while i < 4 do i = i + 1; local j = i; fs[i] = function() j = j * 2; return j end end
  return fs[1](), fs[1](), fs[2](), fs[4]() end)
case("upv.repeat_closures", function() local fs, i = {}, 0
  repeat local k = i; fs[#fs + 1] = function() return k end; i = i + 1 until k >= 2
  return fs[1](), fs[2](), fs[3]() end)
