-- Tier 2: iterators written in Lua (closures with state, functions of state
-- and control) are inlined in 'for ... in' loops: their results, their end,
-- errors and yields in them, other functions at the same place, hooks.

local function values(t) local i = 0; return function() i = i + 1; return t[i] end end
local function range(n) return function(s, c) if c < s then return c + 1 end end, n, 0 end
local function range2(n) return function(s, c) if c >= s then return nil end return c + 1, c * 2 end, n, 0 end
local function many(t) return function(s, c) c = c + 1; local v = s[c]; if v ~= nil then return c, v, v end end, t, 0 end
local function run(t)
  local s = 0
  for v in values(t) do s = s + v end
  for i in range(#t) do s = s + i end
  for i, j in range2(#t) do s = s + i - j end
  for i, v, w, x in many(t) do s = s + v * w; if x ~= nil then error("x") end end
  return s
end
local t = {}; for i = 1, 50 do t[i] = i end
for k = 1, 300 do run(t) end
print(run(t))
-- false as first value goes on; nil in the middle ends
local function f1(n) local i = 0; return function() i = i + 1; if i > n then return end return i % 2 == 0, i end end
local function g1() local a, b = 0, 0; for x, y in f1(20) do if x then a = a + y else b = b + 1 end end return a, b end
for k = 1, 300 do g1() end print(g1())
-- change of types
local function g2(t) local r = 0; for v in values(t) do if type(v) == "string" then r = r .. v else r = r + v end end return r end
for k = 1, 300 do g2(t) end
print(g2 {1, 2.5, "a", 3 .. "", "z"}, g2 {1.5, 2}, g2 {})
-- error in iterator
local function bad(n) local i = 0; return function() i = i + 1; if i > n then error("stop " .. i) end return i end end
local function g3(n) local s = 0; for i in bad(n) do s = s + i; if s > 400 then break end end return s end
for k = 1, 300 do g3(100) end
print(xpcall(g3, debug.traceback, 5))
-- yields
local function g4(n) local s = 0; for i in function(_, c) c = (c or 0) + 1; if c > n then return end; if c % 7 == 0 then coroutine.yield(c) end return c end do s = s + i end return s end
local co = coroutine.wrap(function() for i = 1, 200 do g4(6) end return "r", g4(30) end)
for i = 1, 5 do print(co()) end
-- the iterator changes
local other = function(s, c) if c < s then return c + 2 end end
local function g5(it, n) local s = 0; for i in it, n, 0 do s = s + i end return s end
local r1 = range(1)
for k = 1, 400 do g5(r1, 20) end
print(g5(r1, 9), g5(other, 9), g5(setmetatable({}, {__call = function(_, s, c) if c < s then return c + 3 end end}), 9))
for k = 1, 400 do g5(other, 20) end
print(g5(r1, 9), g5(other, 9))
-- closing value
local log = {}
local function g6(n) local s = 0
  for i in function(s, c) if c < s then return c + 1 end end, n, 0, setmetatable({}, {__close = function() log[#log + 1] = 1 end}) do s = s + i; if s > 50 then break end end return s end
for k = 1, 300 do g6(20) end print(g6(5), #log)
-- control variable is captured and changed copies
local function g7(n) local fs = {}; for i in range(n) do local i2 = i; fs[#fs + 1] = function() i2 = i2 + 1; return i2 end end return fs end
for k = 1, 300 do g7(5) end local fs = g7(5) print(fs[1](), fs[1](), fs[5]())
-- nested iterators
local function filter(it, s, c, p) return function(s, c) repeat c = it(s, c) until c == nil or p(c) return c end, s, c end
local function g8(n) local s = 0; local it, a, b = range(n); for i in filter(it, a, b, function(x) return x % 3 == 0 end) do s = s + i end return s end
for k = 1, 300 do g8(40) end print(g8(40))
-- debug.getlocal within the loop
local function g9(n) local s = 0; for i, j in range2(n) do s = s + i; if i == n then local out = {} for k = 1, 12 do local nm, v = debug.getlocal(1, k); if type(v) == "number" then out[#out + 1] = nm .. "=" .. v end end return table.concat(out, " ") end end return s end
for k = 1, 300 do g9(9) end print(g9(9))
-- hooks
local cnt = 0
debug.sethook(function() cnt = cnt + 1 end, "l"); g5(r1, 9); g8(9); debug.sethook(); print(cnt)
cnt = 0
debug.sethook(function() cnt = cnt + 1 end, "cr"); g5(r1, 9); g8(9); debug.sethook(); print(cnt)

do  -- typed results, objects, lists, nested loops, tail calls
-- results used through types, several results fewer/more than returned, nested, recursion, upvalues in frame
local function run(name, f, ...) for k = 1, 300 do f(...) end print(name, f(...)) end
local function vals(t) local i, n = 0, #t; return function() i = i + 1; if i <= n then return t[i] end end end
local function pts(t) local i = -2; return function() i = i + 3; if t[i] then return t[i], t[i+1], t[i+2] end end end
local T = {}; for i = 1, 60 do T[i] = i * 0.5 end
run("pts", function() local s = 0; for x, y, z in pts(T) do s = s + x * y - z end return s end)
run("pts2", function() local s = 0; for x in pts(T) do s = s + x end return s end)
run("pts5", function() local s = 0; for x, y, z, w, v in pts(T) do s = s + x; if w or v then s = -1 end end return s end)
local O = {}; for i = 1, 30 do O[i] = {x = i, y = i * 2} end
run("obj", function() local s = 0; for o in vals(O) do s = s + o.x * o.y end return s end)
run("nest", function() local s = 0; for o in vals(O) do for p in vals(O) do s = s + o.x * p.y; if p.x > o.x then break end end end return s end)
run("upv", function() local i = 0; local s = 0; for v in function() i = i + 1; return T[i] end do s = s + v end return s, i end)
run("upv2", function() local s = 0; for v in function(_, c) s = s + 1; c = (c or 0) + 1; if c < 30 then return c end end do s = s + v end return s end)
local function tree(d) if d == 0 then return {} end return {tree(d-1), tree(d-1), v = d} end
local function walk(t) if t[1] then for _, c in function(s, i) i = i + 1; local c = s[i]; if c then return i, c end end, t, 0 do N = N + 1; walk(c) end end end
run("tree", function(t) N = 0; walk(t); return N end, tree(5))
-- list with links
local L; for i = 40, 1, -1 do L = {v = i, n = L} end
run("list", function() local s = 0; for n in function(s, c) if c then return c.n end return s end, L do s = s + n.v end return s end)
run("list2", function() local s = 0; for n, v in function(s, c) if not c then return s, s.v end c = c.n; if c then return c, c.v end end, L do s = s + v end return s end)
-- strings
run("str", function() local s = {}; for w in (function(str) local p = 1; return function() if p > #str then return nil end local c = str:sub(p, p); p = p + 1; return c end end)("hello world") do s[#s+1] = w end return table.concat(s, "-") end)
-- goto continue, break and nested closures
run("goto", function() local s = 0; for v in vals(T) do if v % 1 == 0 then goto cont end s = s + v; if v > 20 then break end ::cont:: end return s end)
-- iterator that calls another
run("chain", function() local it = vals(T); local s = 0; for a, b in function() local x = it(); if x then return x, it() end end do s = s + a * (b or 1) end return s end)
-- vararg result iterators, returning a call
run("tail", function() local it = vals(T); local s = 0; for a in function() return it() end do s = s + a end return s end)
run("multi", function() local s = 0; for a, b in function(_, c) c = (c or 0) + 1; if c > 20 then return end return c, math.max(c, 7) end do s = s + a * b end return s end)
-- iterator changed in the loop through debug
run("setl", function() local s = 0; for v in vals(T) do s = s + v; if v == 5 then debug.setlocal(1, 2, vals({100})) end end return s end)
-- error inside with bad types
print(pcall(function() for k = 1, 500 do for v in vals(k < 400 and T or 5) do end end end))
print(pcall(function() for k = 1, 500 do local f = k < 450 and vals(T) or 5; for v in f do end end end))
-- gc while iterating
run("gc", function() local n = 0; for t in function(_, t) n = n + 1; if n < 60 then return {n, t and t[1]} end end do if t[1] ~= n or (t[2] or 0) ~= n - 1 then error "x" end end return n end)
end

do  -- other iterators at a place that had an inlined one
-- __call iterator after inline, coroutine.wrap iterator, next as iterator, string gmatch
local function run(name, f, ...) for k = 1, 300 do f(...) end print(name, f(...)) end
local function g(it, s, c) local n = 0; for a, b in it, s, c do n = n + 1; if n > 50 then break end end return n end
local function cnt(n) return function(_, c) c = (c or 0) + 1 if c <= n then return c, -c end end end
run("cnt", g, cnt(20))
run("next", g, next, {1, 2, 3, a = 1})
run("cnt", g, cnt(20))
run("call", g, setmetatable({}, {__call = function(self, s, c) c = (c or 0) + 1 if c <= 9 then return c end end}))
run("wrap", function() return g(coroutine.wrap(function() for i = 1, 9 do coroutine.yield(i, i) end end)) end)
run("gm", function() return g(("a b c d"):gmatch("%a")) end)
-- alternating iterators: one place, many functions
local its = {cnt(3), next, function(s, c) if not c then return true, 1 end end, cnt(5)}
run("alt", function() local s = 0; for i = 1, 40 do local f = its[i % 4 + 1]; s = s * 3 % 1000 + g(f, {5, 6, x = 1}) end return s end)
-- methods as iterators over objects
local V = {}; V.__index = V
function V:each() return V.step, self, 0 end
function V.step(self, i) i = i + 1; if i <= self.n then return i, self[i] end end
function V:points() local x, y = 0, 1; return function() x = x + 1; if x > self.w then x = 1; y = y + 1; if y > self.h then return nil end end return x, y, self.d[(y - 1) * self.w + x] end end
local v = setmetatable({n = 6, 1, 2, 3.5, 4, "5", 6}, V)
local m = setmetatable({w = 5, h = 4, d = {}}, V); for i = 1, 20 do m.d[i] = i / 2 end
run("each", function() local s = 0; for i, x in v:each() do s = s + x * i end return s end)
run("points", function() local s = 0; for x, y, d in m:points() do s = s + x * y * d end return s end)
run("points nest", function() local s = 0; for x, y, d in m:points() do for i, z in v:each() do s = s + x * y * d + z end end return s end)
-- error in metamethod within the iterator with traceback
local T = setmetatable({}, {__index = function(t, k) if k > 30 then error("idx", 2) end return k end})
local function h(lim) local s = 0; for i, v in function(t, c) c = c + 1; if c <= lim then return c, t[c] end end, T, 0 do s = s + v end return s end
run("idx", h, 20); print(select(2, xpcall(h, debug.traceback, 40)):gsub("0x%x+", ""))
-- getinfo in an iterator
local function it2(s, c) c = c + 1; if c == 299 then print(debug.getinfo(1, "n").name, debug.getinfo(1, "n").namewhat, debug.getinfo(2, "l").currentline, debug.traceback("tb")) end if c < s then return c end end
for i in it2, 400, 0 do end
-- yield inside iterator called by an inlined function
local function y(c) if c % 5 == 0 then coroutine.yield(c) end return c + 1 end
local co = coroutine.wrap(function() local s = 0 for i in function(_, c) c = y(c) if c < 400 then return c end end, nil, 0 do s = s + i end return "e", s end)
local n, l = 0; repeat local a, b = co(); n = n + 1; l = b until a == "e"; print(n, l)
-- integer overflow in the iterator, floats
run("flt", function() local s = 0; for x in function(_, c) c = c + 0.25; if c < 3 then return c end end, nil, 0 do s = s + x end return s end)
run("ovf", function() local s = 0; for x in function(_, c) c = c + math.maxinteger // 4; if c > 0 then return c end end, nil, 0 do s = s ~ x end return s end)
end
