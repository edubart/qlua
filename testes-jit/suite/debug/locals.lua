-- Locals, upvalues, user values and metatables through the debug library.
local L = dofile "../_lib.lua"
local case, p, try = L.case, L.p, L.try
local function vars(lv) local r, k = {}, 1 while true do local n, v = debug.getlocal(lv + 1, k); if not n then break end if n:sub(1, 1) ~= "(" then r[#r + 1] = n .. "=" .. L.show(v) end k = k + 1 end return table.concat(r, " ") end
case("locals", function()
  local a, b = 1, "x"; local r = {}
  do local c = 2.5; r[1] = vars(1) end
  for k = 1, 2 do local d = k * 2; r[#r + 1] = vars(1) end
  local function f(x, y, ...) local z = x; return vars(1), debug.getlocal(1, -1), select(2, debug.getlocal(1, -2)), debug.getlocal(1, -3), debug.getlocal(1, 50) end
  r[#r + 1] = L.show(f(5, nil, "v1", "v2")); return table.concat(r, " | ")
end)
case("setlocal", function(i)
  local n, s = 1, 0
  local function set(v) for k = 1, 10 do if debug.getlocal(2, k) == "n" then return debug.setlocal(2, k, v) end end end
  for k = 1, 30 do s = s + n; if k == 10 then set(2.5) elseif k == 20 then set(3) end end
  local function va(...) debug.setlocal(1, -1, "new"); return ... end
  return s, n, va(1, 2), debug.setlocal(1, 99, 1), pcall(debug.setlocal, 50, 1, 1)
end)
case("params", function(i) local function f(a, b, ...) end return debug.getlocal(f, 1), debug.getlocal(f, 2), debug.getlocal(f, 3), debug.getlocal(print, 1), pcall(debug.getlocal, 50, 1) end)
case("coro", function(i) local co = coroutine.create(function(a) local b = a + 1; coroutine.yield(b); return b end); coroutine.resume(co, 5); local n, v = debug.getlocal(co, 1, 2); debug.setlocal(co, 1, 2, "set"); local _, r = coroutine.resume(co); return n, v, r end)
case("upvalues", function(i)
  local a, b = 1, 2; local function f() a = a + 1; return a, b end; local function g() return b end
  local n1, v1 = debug.getupvalue(f, 1); local s = debug.setupvalue(f, 2, "B"); local same = debug.upvalueid(f, 2) == debug.upvalueid(g, 1); local x = g()
  local c = 100; local function h() return c end; debug.upvaluejoin(f, 1, h, 1); f(); f()
  return n1, v1, s, same, x, c, a, debug.getupvalue(f, 3), debug.setupvalue(f, 3, 1), debug.getupvalue(string.rep, 1), debug.upvalueid(f, 9), pcall(debug.upvaluejoin, f, 9, h, 1)
end)
case("hotup", function(i) local n, s = 1, 0; local function f() return n end for k = 1, 50 do s = s + f() + n; if k % 10 == 0 then debug.setupvalue(f, 1, k / 4) end end return s, n end)
case("stripped", function(i) local a = 1; local f = load(string.dump(function(x) local y = x; return y, a end, true)); return debug.getlocal(f, 1), debug.getupvalue(f, 1) end)
-- metatables of basic types, which only the debug library can set
case("metatables", function(i)
  debug.setmetatable(1, {__index = function(n, k) return k .. n end, __call = function(n, x) return n * x end, __len = function(n) return n end}); debug.setmetatable(nil, {__index = function() return "nil!" end, __add = function() return "nil+" end}); debug.setmetatable(true, {__call = function(b, x) return b, x end}); debug.setmetatable(print, {__index = {name = "function"}, __concat = function(a, b) return "fun" end})
  local n, u = 5, nil; local r = {n.x, n(3), #n, u.x, u + 1, u + u, (true)(1), print.name, print .. "x", (2.5).y}
  debug.setmetatable(1, nil); debug.setmetatable(nil, nil); debug.setmetatable(true, nil); debug.setmetatable(print, nil)
  return (select(2, pcall(function() return n.x end))), table.unpack(r)
end)
case("misc", function(i) return debug.getmetatable("").__index == string, debug.getmetatable({}), debug.getuservalue(1), debug.setuservalue ~= nil, type(debug.getregistry()), pcall(debug.setmetatable, {}, 1), pcall(debug.setuservalue, 1, 1), debug.getuservalue(io.stdout, 1), pcall(debug.setuservalue, io.stdout, 1, 5) end)
try(debug.getlocal, 1); try(debug.getupvalue, 1, 1); try(debug.traceback, 5, {}); try(debug.upvalueid, print, 1); try(debug.getinfo, {}, "S"); try(debug.getlocal, print, "x"); try(debug.upvaluejoin, print, 1, print, 1)
