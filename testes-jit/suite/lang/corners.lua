-- Rare paths of the compiler and the core that the other files do not reach
-- (found with testes-jit/coverage.sh).
local L = dofile "../_lib.lua"
local case, p, try = L.case, L.p, L.try
-- constants of each type that are declared one by one, so that the compiler folds them
do local n <const> = nil; local t <const> = true; local f <const> = false; local i <const> = 3; local d <const> = 0.5; local s <const> = "s"
  case("folded", function(k) local r = {n = n, t = t, f = f, [i] = d, [s] = i}; local function g() return n, t, f, i + d, s end
    if t then r.a = 1 end if f then r.a = 2 end if n == nil then r.b = not n end return r.n, r.t, r.f, r[3], r.s, r.a, r.b, t == true, n or f, t and i, g() end)
end
-- conflicts in multiple assignment: a table variable and its index change in the same statement
case("conflict", function(k)
  local t, i = {10, 20, x = {y = 5}}, 1; local u = t
  t[i], t, i = "a", {}, 2; local r1 = u[1] == "a" and i
  local w = u; w.x.y, w, w = 6, w.x, w; local v = u; local function up() v[1], v = "up", {}; return u[1], next(v) end
  i, u[i], u[i + 1] = 9, "two", "three"; local z = {}; local z0 = z; local function up2() z.x, z = 1, {}; return z0.x, z.x end; return r1, u.x.y, u[2], u[3], (up()), up2()
end)
-- the vararg table as a value, captured, stored, with a changed or wrong 'n'
local function whole(...t) return t end
local function capture(...t) return function(v) t[#t + 1] = v; return t.n, #t end end
local function badn(n, ...t) t.n = n; return ... end
local function passn(...t) t.n = t.n + 1; return ... end
case("vararg", function(k) local f = capture(1, 2); return whole(1, nil, 3).n, whole().n, whole("a")[1], f(5), f(6), select("#", passn(1, 2)), select("#", badn(1, 7, 8, 9)), pcall(badn, -1, 1), pcall(badn, "x", 1), pcall(badn, 1.5, 1), pcall(badn, 1 << 40, 1) end)
-- yields in __close at the end of a block, in a loop, and in __pairs
case("closeyield", function(k)
  local log = {} local function C(n) return setmetatable({}, {__close = function() log[#log + 1] = n; coroutine.yield(n); log[#log + 1] = -n end}) end
  local w = coroutine.wrap(function() do local a <close>, b = C(1), 5; local c <close> = C(2); log[#log + 1] = "in" end for q = 1, 2 do local d <close> = C(q + 2) if q == 2 then break end end return "end" end)
  local r = {} for q = 1, 5 do r[q] = tostring(w()) end return table.concat(r, " "), table.concat(log, " ")
end)
case("pairsyield", function(k) local t = setmetatable({}, {__pairs = function(t) coroutine.yield "p"; return next, {5}, nil end}); local w = coroutine.wrap(function() local s = 0 for _, v in pairs(t) do s = s + v end return s end) return w(), w() end)
-- _ENV declared global; names of globals that are functions or missing
for _, s in ipairs{"global _ENV; x = 1", "local _ENV <const> = {}; x = 1; return x", "global *; global _ENV; return y", "global x; function x() return 1 end; return x()", "global t <const>; function t.f() end", "global t; function t.f() return 2 end; return t.f()", "global <const> x; function x() end"} do local f, e = load(s, "=s", "t", {t = {}}); print(s, f and L.show(pcall(f)) or e) end
-- borders: keys at powers of two up to the largest integer
case("border", function() local t, n = {}, 1; for b = 0, 62 do t[1 << b] = true end t[3] = 1; local b = #t; return t[b] ~= nil and (b == math.maxinteger or t[b + 1] == nil) end)
case("maxborder", function() local t = {} for b = 1, 63 do t[(1 << b) - 1] = true end t[2] = 1; local b = #t; return t[b] ~= nil and (b == math.maxinteger or t[b + 1] == nil) end)
-- equality of userdata and light userdata; pointers as text
case("userdata", function() local f, g = io.stdout, io.stderr; local function a() return f end local function b() return f, g end local id = debug.upvalueid(a, 1); return f == g, f == io.stdout, f == id, id == debug.upvalueid(b, 1), id == debug.upvalueid(b, 2), type(id), ({[id] = 1})[id], select(2, pcall(string.rep, id)), select(2, pcall(function() return id + 1 end)), select(2, pcall(function() return f < g end)) end)
p(("%p"):format(1), ("%p"):format(nil), ("%10p"):format(true), ("%p"):format(io.stdout) == ("%p"):format(io.stdout), ("%p"):format("a") == ("%p"):format("a"), ("%p"):format({}) ~= ("%p"):format(nil), pcall(string.format, "%.3p", {}))
-- a stack overflow while a message handler runs; many arguments for a coroutine; coroutines in coroutines
do local n = 0 local function deep() n = n + 1; return deep() + 1 end local ok, e = xpcall(deep, function(m) return deep() end); print(ok, (tostring(e):gsub("^.-:%d+: ", "")), n > 1000) end
do local co = coroutine.create(function(...) coroutine.yield(select("#", ...)) return table.unpack({}, 1, 500000) end); local ok, n = coroutine.resume(co, table.unpack({}, 1, 400000)); p(ok, n, select("#", coroutine.resume(co))); co = coroutine.create(function(...) return select("#", ...) end); p(pcall(function() return coroutine.resume(co, table.unpack({}, 1, 999980)) end)) end
do local outer = coroutine.running(); local c1; c1 = coroutine.create(function() local c2 = coroutine.create(function() p(pcall(coroutine.close, c1)); p(pcall(coroutine.close, outer)); p(coroutine.resume(c1)) end) coroutine.resume(c2) end) coroutine.resume(c1); p(debug.getinfo(c1, print, "S").what, debug.traceback(c1, nil)) end
-- constants beyond the reach of an instruction with an index of 17 bits
do
  local t = {} for i = 1, 132000 do t[i] = i .. ".5" end
  local f = assert(load("local t = {" .. table.concat(t, ",") .. "} local s, x = 0, {} for i = 1, 3 do s = s + 140000.25; x.far140001 = i; s = s - #'far' .. '' end if t[1] == 'far140002' then return end return #t, t[132000], s, x.far140001, pcall(function(a) return a.far140003 end)", "=far"))
  p(f()); p(assert(load(string.dump(f)))()); print(select(2, pcall(load("local t = {" .. table.concat(t, ",") .. "} local a = {}; a.far140004.x = 1", "=far"))))
end
-- names in messages and tracebacks: metamethods of unary operators, a hook, constants
do local mt = {} for _, e in ipairs{"unm", "bnot", "len", "close"} do mt["__" .. e] = function() mt.s = debug.traceback(e, 1):match "traceback:\n([^\n]*)"; return 1 end end local o = setmetatable({}, mt); local r = -o; print(mt.s); r = ~o; print(mt.s); r = #o; print(mt.s); do local c <close> = o end print(mt.s); local s; debug.sethook(function() s = debug.getinfo(1, "n").namewhat .. debug.traceback("", 1):match "traceback:\n([^\n]*)"; debug.sethook() end, "l")
  local x = 1; print(s) end
-- dumped functions with constants of every type, long distances between lines, and none of their information
do local src = "local t = {a = nil, b = true, c = false, d = 1, e = 2.5, f = 's', g = '" .. ("long"):rep(20) .. "'} t.x = nil; t.y = true; t.z = false; if t.a == nil and t.b == true and t.c ~= false then end" .. ("\n"):rep(300) .. "local function f(x) return x.y.z end return t.b, t.c, t.e, #t.g, t.y, t.z, select(2, pcall(f, {}))" .. (" t = nil"):rep(0); local f = load(src, "=d"); local g = load(string.dump(f)); local h = load(string.dump(f, true)); p(f()); p(g()); p(h()) end
do local parts = {} for i = 1, 200 do parts[i] = "x = x + " .. i .. ((i % 50 == 0) and ("\n"):rep(200) or "\n") end local f = load("local x = ...; " .. table.concat(parts) .. " return x.y.z", "=l"); local g = load(string.dump(f)); print(pcall(f, 1)); print(pcall(g, 1)); print(pcall(g, "a")) end
