-- The basic functions, load and dump, require, warn, os.
local L = dofile "../_lib.lua"
local case, p, try = L.case, L.p, L.try
-- pcall, xpcall, error, assert: levels, values, handlers
case("error", function(i) local t = {}; return select(2, pcall(error)), select(2, pcall(error, nil)), select(2, pcall(error, t)) == t, select(2, pcall(error, "m", 0)), select(2, pcall(error, "m", 1)), select(2, pcall(error, "m", 2)), select(2, pcall(error, 42, 2)), pcall(error, true) end)
local function lev(n) error("level" .. n, n) end
local function mid(n) lev(n); return 1 end
case("levels", function(i) return select(2, pcall(mid, 1)), select(2, pcall(mid, 2)),
  select(2, pcall(mid, 3)), select(2, pcall(mid, 50)) end)
case("assert", function(i) return select("#", assert(1, 2, 3)), select(2, pcall(assert, false)), select(2, pcall(assert, nil, "msg")), select(2, pcall(assert)), type(select(2, pcall(assert, false, {}))), (assert(i > 0, "x")) end)
case("xpcall", function(i) local function h(e) return "H(" .. tostring(e) .. ")" end return xpcall(function(...) return select("#", ...), ... end, h, 1, nil), select(2, xpcall(error, h, "e", 0)), select(2, xpcall(function() local x = nil + 1 end, h)), select(2, xpcall(error, function(e) error "again" end, "x")) ~= nil, select(2, pcall(xpcall)), select(2, pcall(xpcall, print)) end)
case("nested", function(i) local ok, e = pcall(function() local ok, e = pcall(error, "in", 0); error(e .. "+out", 0) end) return ok, e, pcall(pcall), pcall(pcall, error, "x") end)
case("errobj", function(i) local E = setmetatable({}, {__tostring = function(s) return "E" .. s.n end}); E.n = i % 2; local ok, e = pcall(function() error(E) end) return ok, e == E, tostring(e) end)
-- type, select, rawequal, next, print with __tostring and __name
p(type(nil), type(print), pcall(type), rawequal("a" .. "b", "ab"), rawequal({}, {}), _VERSION, _G._G == _G)
print(nil, true, 1, 1.0, "s", setmetatable({}, {__tostring = function() return "obj" end})); io.write("w", 1, 2.5, "\n"); try(print, setmetatable({}, {__tostring = function() return 1 end})); print()
-- load: dump and undump, stripped or not, upvalues, modes
local function up() local a, b = 1, 2; return function(x, ...) a = a + x; for i = 1, 3 do b = b + i end return a, b, ... end end
case("dump", function(i)
  local f = up(); f(1); local s, s2 = string.dump(f), string.dump(f, true)
  local g, h = load(s, "g", "b"), load(s2, "h", "b")
  debug.setupvalue(g, 1, 10); debug.setupvalue(g, 2, 20); debug.upvaluejoin(h, 1, g, 1); debug.upvaluejoin(h, 2, g, 2)
  return #s > #s2, g(5, "v"), h(1), g(1), select(2, pcall(load(string.dump(function() local t; return t.x end, true)))), select(2, pcall(load(string.dump(function() local t; return t.x end))))
end)
case("dumpall", function(i)
  local src = [[local K <const> = 5; local t = {1, 2.5, "s", true, nil, [K] = -1, x = {y = "]] .. ("long"):rep(20) .. [["}}
    local function fact(n) if n <= 1 then return 1 end return n * fact(n - 1) end
    local s = 0; for i = 1, 10 do s = s + i // 3 end; for k, v in ipairs(t) do s = s + #tostring(v) end
    local ok, e = pcall(function() local z <close> = setmetatable({}, {__close = function() s = s + 100 end}); error "x" end)
    goto done; s = 0; ::done:: return s, fact(10), t.x.y, e, ...]]
  local f = assert(load(src, "=src")); local g = assert(load(string.dump(f), "x", "b")); local h = assert(load(string.dump(g, true), "x", "b"))
  return string.dump(g) == string.dump(f), f(1), g(1), h(1)
end)
do   -- binary chunks that are cut or changed in the header
  local s = string.dump(function(a) return a + 1.5, "k", {} end); local r = {}
  for k = 0, #s - 1, 7 do local f, e = load(s:sub(1, k), "=cut", "b"); r[tostring(e)] = (r[tostring(e)] or 0) + 1 end
  local ks = {} for k, v in pairs(r) do ks[#ks + 1] = k .. "*" .. v end table.sort(ks); print(table.concat(ks, "|"))
  for k = 1, 24 do local f, e = load(s:sub(1, k - 1) .. string.char(s:byte(k) ~ 0x55) .. s:sub(k + 1), "=chg", "b"); print(k, f and "loads" or e) end
end
-- require and package
package.preload.pre = function(...) return {args = select("#", ...), name = (...)} end
p(require("pre").name, require("pre") == package.loaded.pre, select(2, require "pre")); package.preload.none = function() end; p(require "none"); package.preload.f = function() return false end; p(require "f", package.loaded.f)
local ok, e = pcall(require, "no.such.module"); print(ok, (e:gsub("\n%s*no file[^\n]*", "+")))
p(package.searchpath("base", "./?.lua;../?.lua"), package.searchpath("no.such", "./?.lua;x/?", ".", "/"), package.searchpath("a-b", "?", "-", "+")); p(package.config, #package.searchers, type(package.path), type(package.cpath)); p(package.loadlib("./nofile.so", "f")); p(package.loadlib("./nofile.so", "*"))
do local old = package.path; package.path = "../?.lua"; local m, where = require "_lib"; p(type(m.show), where, package.loaded._lib == m); package.path = 5; try(require, "zz"); package.path = nil; try(require, "zz"); package.path = old; local s = package.searchers; package.searchers = nil; try(require, "zz"); package.searchers = {function() return "\n\tmine" end, function() return function(n, x) return n .. tostring(x) end, "X" end}; p(require "zz"); package.searchers = s end
try(dofile, "nofile.lua"); p(loadfile "nofile.lua"); try(dofile, "../_lib.lua"); p(loadfile("../_lib.lua", "b")); p(type(loadfile("../_lib.lua", "t", {})))
-- os
p(os.time{year = 2024, month = 2, day = 30, hour = 12} == os.time{year = 2024, month = 3, day = 1, hour = 12}, os.date("!%Y-%m-%d %H:%M:%S", 0), os.date("!%c|%x|%X|%p|%A|%B|%j|%%", 86400 * 45), os.date("!*t", 1e9 | 0).yday, os.date("*t").isdst ~= nil)
do local t = os.date("!*t", 951782400); p(t.year, t.month, t.day, t.hour, t.min, t.sec, t.wday, t.yday, t.isdst); local u = {year = 2000, month = 14, day = -3, hour = 0}; os.time(u); p(u.year, u.month, u.day) end
try(os.date, "%Ez", 0); try(os.date, "%Q", 0); try(os.date, "%", 0); try(os.date, "*t", 1 << 60); try(os.time, {year = 2000}); try(os.time, {year = 2000, month = "x", day = 1}); try(os.time, {year = 1e100, month = 1, day = 1}); try(os.time, {year = 1 << 40, month = 1, day = 1}); try(os.time, {year = 2000, month = 1.5, day = 1}); try(os.date, 5); try(os.date, "!%H", "x")
p(os.difftime(5, 3), type(os.clock()), type(os.time()), os.getenv "NO_SUCH_VARIABLE", os.setlocale(), os.setlocale(nil, "all"), os.setlocale "C", os.setlocale("no_such_locale"), os.setlocale("", "numeric") ~= nil); os.setlocale "C"; try(os.setlocale, "C", "nope"); p(os.rename("nofile1", "nofile2")); p(os.remove "nofile1"); try(os.getenv)
-- collectgarbage's rarely used forms are in lang/gc.lua; warn
try(warn); if not T then try(warn, 1) end try(warn, {})   -- (the test library stops at a warning)
if not T then warn "@on"; warn("a", "b", "c"); warn "@off"; warn "silent"; warn "@unknown" end
-- the exit status, and a variable closed on the way out
local bye <close> = setmetatable({}, {__close = function() print "closed at exit" end})
os.exit(3, true)
