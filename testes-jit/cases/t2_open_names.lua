-- consumers of open calls that are Lua functions under the names of library functions, inlined, and
-- fail or yield inside; float '%' of every pair of special values, with the sign of NaNs
local abs, sin, max, floor, sqrt = math.abs, math.sin, math.max, math.floor, math.sqrt
local function san(s) return (tostring(s):gsub("0x%x+", "P"):gsub("\n%s*", "|")) end
local function H(m) return san(debug.traceback(m, 2)) end
local function P(...) local t = table.pack(...) for i = 1, t.n do local x = t[i] t[i] = math.type(x) == "float" and string.format("%a", x) or tostring(x):find("0x") and type(x) or tostring(x) end print(table.concat(t, " ")) end
-- consumers named as library functions but Lua functions, inlined, that fail, or yield, inside
local names = {"format", "sub", "byte", "char", "type", "select", "max", "min", "floor", "abs", "sin", "sqrt", "ipairs", "len", "rep", "tostring", "unpack", "insert", "assert", "rawget", "next", "exp"}
for _, nm in ipairs(names) do
  local src = ([[local lib, abs, max, dbg = ...
    local function in2(x, y) return x + y * 0.5 end
    lib.NAME = function(a, b, c) local z = in2(b, a); if z == lib.stop then z = lib.f(z) end; return z end
    return function(n) local s, r = 0.0, 0 for i = 1, n do s = s + lib.NAME(i, abs(i * -0.5)); r = r + lib.NAME(s % 7, max(i, abs(-i))) * 0.25; s = s + lib.NAME(abs(i), 1) end return s, r end]]):gsub("NAME", nm)
  local lib = {}
  local f = load(src, "=" .. nm)(lib, abs, max)
  P(f(100))
  for _, w in ipairs{function(z) error("E" .. z) end, function(z) return z, coroutine.yield(z) end, function(z) return debug.traceback("T") and 5 end, function() return nil end, function() return "9" end} do
    lib.f = w; lib.stop = 40 * 0.5 + 40 * 0.5
    local co = coroutine.create(function(n) return xpcall(f, H, n) end)
    P(coroutine.resume(co, 100)); if coroutine.status(co) == "suspended" then P(coroutine.resume(co, 3)) P(coroutine.status(co)) end
    lib.stop = nil; P(xpcall(f, H, 50))
  end
end
-- '%'
local inf, nan = 1/0, 0/0
local vals = {0.0, -0.0, 1, -1, 2, 3, -3, 0.5, -0.5, 0.1, 7.25, 1e15, 4503599627370495.5, 4503599627370496.0, 4503599627370497, 2^53, 2^53 - 1, 9007199254740993, math.maxinteger, math.mininteger, 1e300, 1e-300, 5e-324, inf, -inf, nan, -nan, 2^63, 1/3, "3", "0x10", "2.5", 0, 1e16, -1e16, 100, 360.0, 2^1023, 2^-1022}
local function md(n, a, b) local r for i = 1, n do r = a % b end return r end
local function md2(n, a, b) local s = 0.25 for i = 1, n do s = (s + a % b) % 3.5; s = s + (b % 7) + (a % 2.5); if s ~= s then s = 1.0 end end return s end
local function md3(n, a, b) local function m(x, y) return x % y end local s for i = 1, n do s = m(a, b) end return s end
local fs = {}
for i, k in ipairs{"3", "3.0", "0.1", "-2.5", "0.0", "2^53", "1e300", "7", "-7", "0"} do fs[i] = load("return function(n, a) local r, q for i = 1, n do r = a % " .. k .. "; q = i * 0.5 % " .. k .. " end return r, q end", "=c")() end
for _, a in ipairs(vals) do for _, b in ipairs(vals) do
  P(pcall(md, 6, a, b)); P(pcall(md2, 6, a, b)); P(pcall(md3, 6, a, b)) end
  for k, f in ipairs(fs) do P(k, xpcall(f, H, 6, a)) end end
local mt = {__mod = function(a, b) return type(a) == "number" and a * 2 or 0.75 end}
local o = setmetatable({}, mt)
local function arr(t, u) local s = 0.0 for i = 1, #t do local v = t[i] % u[i] s = s * 0.5 + v if s ~= s then s = 1.0 end end return s end
for k = 1, 12 do local t, u = {}, {} for i = 1, 150 do t[i] = i * 0.75 - 40; u[i] = (i % 7) * 0.5 + 1 end
  if k > 4 then t[k * 10] = k; u[k * 11] = 3 end if k == 9 then t[70] = "12.5" end if k == 10 then u[70] = o end if k == 11 then t[140] = {} end if k == 12 then u[100] = nil end
  P(xpcall(arr, H, t, u)) end
-- big sweep with floats
math.randomseed(42)
local h = 0
local function sweep(n) local h = 0.0 for i = 1, n do local a, b = math.random(-10^6, 10^6) / 64, math.random(1, 4096) / 16 local r = a % b; h = (h * 3 + r) % 1048573.0; r = a % 10; h = h + r % 1.0; r = -a % (b * 0.1); h = h + r end return h end
for i = 1, 20 do P(sweep(3000)) end
