-- Scopes, attributes, global declarations, goto, closing of variables, _ENV.
local L = dofile "../_lib.lua"
local case, p, try = L.case, L.p, L.try
-- constants of every type, folded or not, in every position
local ci <const>, cf <const>, cs <const>, cn <const>, cb <const>, ct <const> = 7, 2.5, "str", nil, false, {1}
case("const", function(i) local t = {[ci] = ci, [cs] = cf}; return ci + i % 2, cf * ci, cs .. ci, cn, not cb, t[7], t.str, ct[1], -ci, ~ci, #cs, ci < cf, ci == 7, cb or cs, ci // 2 end)
case("constup", function(i) local big <const> = 123456789012; local function f() return big + ci, function() return big * cf end end local a, g = f(); return a, g() end)
-- shadowing, blocks, repeat scopes, multiple assignment
local x = 1; do local x = x + 1; do local x = x * 10; p(x) end p(x) end p(x)
case("scopes", function(i) local a, b, c = 1; do local a = a + 1; b = a end repeat local d = (c or 0) + 1; c = d until d > 3; local a = a and a + 5; return a, b, c end)
case("swap", function(i) local a, b, c = i % 2, 2, 3; a, b, c = c, a, b; a, b = b, a; return a, b, c end)
-- goto: continue, nested breaks, backwards, closures made between
case("goto", function(i)
  local s, n, fs = 0, 0, {}
  ::top:: n = n + 1
  for a = 1, 6 do
    for b = 1, 6 do
      if b == a then goto continue end
      if a * b > 20 then goto out end
      s = s + a * b
      ::continue::
    end
  end
  ::out::
  do local v = n; fs[n] = function() v = v + 1; return v end end
  if n < 4 then goto top end
  return s, n, fs[1](), fs[1](), fs[3]()
end)
case("gotoup", function(i) local fs, k = {}, 0; ::a:: local v = k; fs[#fs + 1] = function() return v end; k = k + 1; if k < 3 then goto a end return fs[1](), fs[2](), fs[3]() end)
-- to-be-closed variables: order, errors, breaks, returns, goto, coroutines
local log
local function C(name, err) return setmetatable({}, {__close = function(_, e) log[#log + 1] = name .. ":" .. tostring(e); if err then error(err, 0) end end, __name = name}) end
local function ended(...) local s = table.concat(log, " "); return s, ... end
case("close", function(i) log = {}; do local a <close> = C "a"; local b <close>, k = C "b", 2; local n <close> = nil; local f <close> = false; log[#log + 1] = "body" end return ended() end)
case("closebreak", function(i) log = {}; for k = 1, 5 do local a <close> = C("a" .. k); if k == 2 then goto c end if k == 3 then break end ::c:: end return ended() end)
case("closeret", function(i) log = {}; local function f(...) local a <close> = C "a"; local b <close> = C "b"; return ... end return ended(f(1, 2, 3)) end)
case("closeretcall", function(i) log = {}; local function g(x) log[#log + 1] = "g" return x, x end local function f(x) local a <close> = C "a"; return g(x) end return ended(f(i > 2)) end)
case("closeerr", function(i) log = {}; local ok, e = pcall(function() local a <close> = C "a"; local b <close> = C("b", "eb"); local c <close> = C "c"; error("e0", 0) end) return ended(ok, e) end)
case("closeerr2", function(i) log = {}; local ok, e = pcall(function() local a <close> = C("a", "ea"); do local b <close> = C("b", "eb") end end) return ended(ok, e) end)
case("closebad", function(i) local a <close> = {} end); case("closebad2", function(i) local a <close> = 1 end)
case("closegone", function(i) log = {}; local v = C "v"; local ok, e = pcall(function() local a <close> = v; getmetatable(v).__close = nil end) return ended(ok, e) end)
case("closetail", function(i) log = {}; local function f(n) local a <close> = n % 2 == 0 and C("a" .. n) or nil; if n == 0 then return "end" end return f(n - 1) end return ended(f(5)) end)
case("closeco", function(i) log = {}; local co = coroutine.wrap(function() local a <close> = C "a"; for k = 1, 3 do local b <close> = C("b" .. k); coroutine.yield(k) end return "r" end) return ended(co(), co(), co(), co()) end)
case("closeco2", function(i) log = {}; local co = coroutine.create(function() local a <close> = C("a", "from a"); local b <close> = C "b"; coroutine.yield(1) end) coroutine.resume(co); return ended(coroutine.close(co)) end)
case("yieldinclose", function(i) log = {}; local co = coroutine.wrap(function() local a <close> = setmetatable({}, {__close = function() log[#log + 1] = "in"; coroutine.yield "y"; log[#log + 1] = "out" end}); return "ret" end) local r1, r2 = co(), co(); return ended(r1, r2) end)
case("yieldincloseerr", function(i) log = {}; local co = coroutine.create(function() local a <close> = setmetatable({}, {__close = function(_, e) coroutine.yield("y" .. e); error("e2", 0) end}); error("e1", 0) end) local _, r1 = coroutine.resume(co); local ok, r2 = coroutine.resume(co); return r1, ok, r2, coroutine.status(co) end)
-- global declarations (5.5)
for _, s in ipairs{"global a, b = 1, 2; return a + b", "global a <const> = 5; return a", "global function g(n) if n == 0 then return 0 end return g(n - 1) + 1 end return g(5)", "global *; q = 3; return q, print ~= nil",
    "global <const> *; return type(print)", "global <const> *; zz = 1", "do global k; k = 1; end; return k", "global k; do local k = 2 end; return k", "local e = {}; do local _ENV <const> = e; global k = 9; end; return e.k",
    "global print; print = print; return nope", "global a = 1; global a; return a", "global g1 = nil; return g1", "global g2 = 1; global g2 = 2", "x1 = 1; global y1; return x1", "global function p2() end; global p2 = 3"} do
  local env = setmetatable({}, {__index = _G})
  local f, e = load(s, "=g", "t", env)
  if f then print(s, L.show(pcall(f))) else print(s, e) end
end
-- _ENV as a local, an upvalue, a parameter, a constant; globals through metatables
case("env", function(i)
  local _ENV <const> = {y = i > 3, z = 1}
  z = z + 1; w = function() return y, z end
  return z, w()
end)
case("envparam", function(i) local function f(_ENV, k) v = (v or 0) + k; return v end local e = {}; f(e, 1); f(e, 2.5); return e.v, f({v = 10}, i % 2) end)
case("envnil", function(i) local _ENV = nil; return x1 end); case("envnum", function(i) local _ENV = 5; x1 = 2 end)
case("globals", function(i)
  local env = setmetatable({}, {__index = function(_, k) return "no " .. k end, __newindex = function(t, k, v) rawset(t, k, v * 2) end})
  return load("a = 1; a = a + 1; b = 2; return a, b, c", "=g", "t", env)()
end)
gcount = 0
case("gcount", function(i) for k = 1, 10 do gcount = gcount + 1 end local r = gcount; if i == 20 then gcount = 0.5 end return r > 0, math.type(r) end)
local _ENV = setmetatable({}, {__index = _ENV}); newglobal = 1; p(newglobal, rawget(_ENV, "newglobal"), _G.newglobal)
