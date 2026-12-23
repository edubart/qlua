-- open and tail calls of builtins at the limits of the stack, in vararg functions, with
-- '<close>' variables, late errors with their traceback, constructors, metamethods
local abs, sin, max, floor, sqrt = math.abs, math.sin, math.max, math.floor, math.sqrt
local function san(s) return (tostring(s):gsub("0x%x+", "P"):gsub("\n%s*", "|")) end
-- 1. stack limits: recursion ending in open calls, at each depth near the limit
local function deep(n, x) if n == 0 then return abs(x) end return max(1, (deep(n - 1, x))) end
local function deep2(n, x) if n == 0 then return max(x, abs(x)) end local r = deep2(n - 1, x); return r + max(x, abs(r)) end
for i = 1, 300 do deep(3, i); deep2(3, i) end
print(pcall(deep, 150000, -3)); print(select(2, pcall(deep2, 150000, 1.5)))
for _, n in ipairs{199990, 200500} do local ok, e = pcall(deep, n, 1.5) print(ok, san(e):sub(1, 60)) end
local co = coroutine.wrap(function() local ok, e = pcall(deep, 1e6, 1.5) print(ok, san(e):sub(1, 80)) return deep(100, -1) end)
print(co())
-- 2. exact depth at which it overflows
local d = 0
local function od(x) d = d + 1; return (od(max(1, abs(x)))) end
print(pcall(od, 1) == false, d)
d = 0
local function oe(x) d = d + 1; local r = max(1, abs(x)); oe(r); return max(1, abs(x)) end
print(pcall(oe, 1.5) == false, d)
-- 3. tail call into builtins from a frame at the stack's end
local function grow(n) if n == 0 then return sin(0.5) end local a, b, c, e, f, g, h = 1, 2, 3, 4, 5, 6, 7; return (grow(n - 1)) + a end
for k = 1, 60 do print(coroutine.wrap(function() local s = 0 for i = 1, k do s = s + grow(i) + floor(sqrt(i)) end return s end)()) end
-- 4. vararg + closures + tbc
local log = {}
local function T(n) return setmetatable({}, {__close = function(_, e) log[#log + 1] = n .. ":" .. san(e) end}) end
local function tb(x) local c <close> = T("a"); return sin(x) end
local function tb2(...) local c <close> = T("b"); return max(..., 2, abs((...))) end
local function tb3(x) local c <close> = T("c"); for i = 1, 5 do if i > 2 then return x, max(x, abs(i)) end end end
for i = 1, 100 do tb(i); tb2(i, 3); tb3(i * 0.5) end
print(pcall(tb, "x"), pcall(tb2, {}), pcall(tb3)); print(#log, table.concat(log, ","):sub(-200))
local function up(x) local u = x; local f = function() u = u + 1; return u end; return f, abs(u) end
local function up2(x) local u = x; local g = function() return u end; if x == 50 then _G.keep = g end; return abs(u) end
for i = 1, 100 do local f, v = up(-i); assert(f() == -i + 1 and v == i); up2(i) end
print(keep())
-- 5. more args than taken: argument count edge cases
local function none() return abs() end
for i = 1, 3 do print(select(2, xpcall(none, function(m) return san(debug.traceback(m)) end))) end
local function two(x) return abs(x, 1, 2), max(x, abs(x, 7)), sin(x, x) end
for i = 1, 100 do two(i) end print(two(-3))
-- 6. error in the consumer, position info
local function ce(t, x) return t.a.b(1, abs(x)) end
local function ce2(x, y) return max(x, abs(y)) end
local function ce3(x) return x .. abs(x) end
local ok = {a = {b = function(...) return select("#", ...) end}}
for i = 1, 200 do ce(ok, i); ce2(i, i * 0.5); ce3(i) end
local function H(m) return san(debug.traceback(m)) end
print(xpcall(ce, H, {a = {}}, 1)); print(xpcall(ce2, H, {}, 1)); print(xpcall(ce2, H, 1, {})); print(xpcall(ce2, H, "x", 1)); print(xpcall(ce, H, ok, "z"))
print(xpcall(function() for i = 1, 200 do ce2(i, i < 150 and i or nil) end end, H))
print(xpcall(function() for i = 1, 200 do ce2(i < 150 and i or nil, i) end end, H))
-- 7. SETLIST after big constructors
for i = 1, 100 do local t = {1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47,48,49,50,51,52,53,54,55,56,57,58,59,60, abs(-i)}
  if #t ~= 61 or t[61] ~= i then print("bad", i) end
  local u = {abs(-i), x = 1, max(i, abs(-i))}; if #u ~= 2 then print("bad2") end end
-- 8. wrap / yields through consumer
local w = coroutine.wrap(function(...) local y = coroutine.yield; for i = 1, 200 do y(i, max(i, abs(-i * 1.0))) end return abs(-7) end)
local s = 0; for i = 1, 200 do local a, b = w(); s = s + a + b end; print(s, w()); print(pcall(w))
-- 9. sort comparator, gsub callbacks, metamethods ending in tail builtins
local tt = {}; for i = 1, 200 do tt[i] = (i * 7919) % 211 - 100 end
table.sort(tt, function(a, b) return abs(a) + a * 0.001 < abs(b) + b * 0.001 end); print(table.concat(tt, ","))
print((("1 -2 3 -4 5.5"):rep(20):gsub("[-%d.]+", function(x) return abs(tonumber(x)) end)))
local mt = setmetatable({}, {__index = function(t, k) return abs(k) end, __add = function(a, b) return max(b, abs(b)) end, __call = function(s, x) return sin(x) end, __len = function() return floor(3.5) end, __eq = function(a, b) return max(1, 2) end, __lt = function() return nil end})
local z = 0; for i = 1, 300 do z = z + mt[-i] + (mt + -i) + mt(i) + #mt + (mt < mt and 1 or 0) end print(z)
