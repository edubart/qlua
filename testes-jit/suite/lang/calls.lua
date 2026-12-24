-- Calls: argument and result counts, varargs, tail calls, methods, recursion,
-- closures and upvalues, stack overflow.
local L = dofile "../_lib.lua"
local case = L.case
-- every number of parameters with every number of arguments and results
local fs = {}
for np = 0, 5 do
  local ps = {"a", "b", "c", "d", "e"}
  local sig = table.concat(ps, ", ", 1, np)
  fs[np] = load("return function(" .. sig .. ") return " .. (np == 0 and "" or sig) .. " end", "=f" .. np)()
  fs[np + 10] = load("return function(" .. sig .. (np > 0 and ", " or "") .. "...) return ..." .. (np > 0 and ", " .. sig or "") .. " end", "=v" .. np)()
  fs[np + 20] = load("local g = ... return function(" .. sig .. (np > 0 and ", " or "") .. "...) return g(" .. (np > 0 and sig .. ", " or "") .. "...) end", "=t" .. np)(fs[np])
end
for np = 0, 25 do
  local f = fs[np]
  if f then
    case("args" .. np, function(i)
      local r1 = f(1, nil, i > 1)
      local a, b, c, d = f(1, 2)
      local t = {f(1, 2, 3, 4, 5, 6)}
      local u = {f(1, 2), f(1, 2)}
      return r1, a, b, c, d, #t, #u, (f(5, 6)), select("#", f()), f(f(1, 2), f(3, 4)), f(1, f(2, 3, 4))
    end)
  end
end
-- varargs
local function count(...) return select("#", ...) end
local function sum(...) local s = 0 for i = 1, select("#", ...) do s = s + (select(i, ...)) end return s end
local function named(a, ...t) local s = a for i = 1, t.n do s = s + (t[i] or 0) end t.n = 0; t.x = 1; return s, t.n, t.x, t[1] end
local function named2(...t) local a, b = ... ; t[1] = "changed"; return t.n, a, b, ... end
local function named3(...t) return t[1], t[t.n], t.n, t.zz, t["n"], t[1.0], t[0] end
local function pass(...) return ... end
local function drop(_, ...) return ... end
local function rev(n, ...) if n == 0 then return end local a = ... return (function(...) return ... end)(drop(1, ...)), a end
case("varargs", function(i)
  local t = table.pack(pass(1, nil, nil))
  return count(), count(nil), count(nil, nil), sum(1, 2, 3.5), t.n, pass(1, 2), count(pass()), count((pass())), select(-1, 1, 2, 3), select(2, "a", "b", "c")
end)
case("named", function(i) return named(1, 2, 3), named(1), select("#", named2()), named2(1, 2, 3) end)
case("named3", function(i) return named3(7, 8, 9), named3() end)
case("select", function() return pcall(select, 0), pcall(select, -5, 1), select("#"), pcall(select, "x") end)
case("mix", function(i)
  local function f(...) local a, b, c = ...; local t = {..., "end"}; local u = {"x", ...}; return a, b, c, #t, #u, ... end
  return f(1, 2), f(), f(1, 2, 3, 4)
end)
case("bigargs", function(i)
  local t = {}
  for k = 1, 240 do t[k] = k end
  return count(table.unpack(t)), sum(table.unpack(t)), select(200, table.unpack(t)), math.max(table.unpack(t)), #string.char(table.unpack(t, 1, 200))
end)
-- tail calls keep the stack flat; mutual recursion
local even, odd
function even(n) if n == 0 then return true end return odd(n - 1) end
function odd(n) if n == 0 then return false end return even(n - 1) end
local function loop(n, acc) if n == 0 then return acc end return loop(n - 1, acc + n) end
local function tv(n, ...) if n == 0 then return select("#", ...), ... end return tv(n - 1, n, ...) end
print(even(100001), loop(200000, 0), tv(5), (tv(100)))
case("tail", function(i) return even(i), loop(i * 10, 0.5), tv(3, i > 5) end)
case("tailc", function(i) local function f(s) return s:upper() end local function g(...) return select("#", ...) end return f "abc", g(1, 2), (function() return pcall(error, "x") end)() end)
-- recursion
local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
local function ack(m, n) if m == 0 then return n + 1 elseif n == 0 then return ack(m - 1, 1) end return ack(m - 1, ack(m, n - 1)) end
local function tak(x, y, z) if y >= x then return z end return tak(tak(x - 1, y, z), tak(y - 1, z, x), tak(z - 1, x, y)) end
local function hanoi(n, a, b, c) if n == 0 then return 0 end return hanoi(n - 1, a, c, b) + 1 + hanoi(n - 1, c, b, a) end
print(fib(24), fib(20.0), ack(2, 40), tak(12, 8, 4), hanoi(12, "a", "b", "c"))
local Y = function(f) return (function(x) return x(x) end)(function(x) return f(function(v) return x(x)(v) end) end) end
print(Y(function(self) return function(n) return n == 0 and 1 or n * self(n - 1) end end)(20))
-- closures: shared and fresh upvalues, upvalues of upvalues, writes seen through both
case("closures", function(i)
  local function counter() local n = 0 return function() n = n + 1 return n end, function(v) n = v end end
  local inc, set = counter()
  local other = counter()
  local s = 0
  for k = 1, 10 do s = s + inc(); if k == 5 then set(100.5) end; s = s + other() end
  local fs = {}
  for k = 1, 4 do local x = k; fs[#fs + 1] = function() x = x + k; return x end end
  local w, ws = 1, {}
  while w <= 3 do local z = w; ws[w] = function() z = z * 2; return z, w end; w = w + 1 end
  return s, inc(), fs[1](), fs[1](), fs[4](), ws[2](), ws[2]()
end)
case("deepup", function(i)
  local a, b = 1, "s"
  local function f() local c = 2 return function() local d = 3 return function(x) a = a + x; b = b .. c; d = d + a; return a, b, c, d end end end
  local g = f()()
  g(1); g(i % 2 == 0 and 1 or 0.5)
  return a, b, g(1)
end)
case("repeat", function() local fs, i = {}, 0 repeat local j = i; i = i + 1; fs[i] = function() j = j + 1 return j end until j >= 3; return fs[1](), fs[4](), fs[4](), #fs end)
-- methods
case("methods", function(i)
  local acc = {total = 0}
  function acc.add(self, v, ...) self.total = self.total + v; if ... then return self:add(...) end return self end
  function acc:get(k) return self[k or "total"] end
  return acc:add(1):add(2, 3, 4):get(), acc:get "total", acc.get({total = 9}), pcall(acc.nope, acc)
end)
-- errors of calls
case("callnil", function() local t = {} ; t.x.y() end); case("callnil2", function() local t = {} ; t.x() end); case("callnil3", function() local t = {} ; t:x() end)
case("callnum", function() local n = 5; n() end); case("callglobal", function() undefinedfunction() end); case("callstr", function() ("x")() end); case("callstrm", function() ("x"):nope() end)
case("callup", (function() local u; return function() u() end end)()); case("callres", function() (function() end)()() end)
-- stack overflow: in Lua, through metamethods, through C; the state is usable after it
local depth = 0
local function over() depth = depth + 1; return 1 + over() end
local ok, e = pcall(over); print(ok, e:match "[^\n]*", depth > 1000)
local mt = {}; mt.__index = function(t, k) return t[k + 1] end
ok, e = pcall(function() return setmetatable({}, mt)[1] end); print(ok, e:match "[^\n]*")
mt.__add = function(a, b) return a + b end
ok, e = pcall(function() return setmetatable({}, mt) + 1 end); print(ok, e:match "[^\n]*")
local function viagsub(s) return (s:gsub(".", viagsub)) end
ok, e = pcall(viagsub, "x"); print(ok, e:match "[^\n]*")
local function vpcall(n) local ok, e = pcall(vpcall, n + 1); if not ok then return e end return e end
print((tostring(vpcall(1)):match "[^\n]*"))
local function handler(n) return xpcall(over, function(m) return "handled " .. m:match "[^\n]*" end) end
print(handler()); depth = 0; print(handler(), depth > 1000)
print(pcall(table.unpack, {}, 1, 1e7)); print(pcall(string.rep, "x", -1)); print(select("#", table.unpack({}, 1, 1e5)))
print(fib(15))
