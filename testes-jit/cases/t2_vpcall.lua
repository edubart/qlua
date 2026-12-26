-- 'pcall' of functions that regions inline: errors, yields, tail calls, metamethods
local function g(x, y) if x % 97 == 0 then error("e" .. x) end if x % 89 == 0 then return end return x + 1, y end
local function deep(x) local t = {x, y = x}; return g(t[1], t) end
local function td(x) return deep(x) end
local function err(x) return x.y.z end
local mt = {__add = function (a, b) return a.v + b end}
local M = setmetatable({v = 3}, mt)
local function add(x) return M + x end
local function f(n)
  local s, bad = 0, 0
  for i = 1, n do
    local ok, v, w = pcall(g, i, i)
    if ok then s = s + (v or 0) + (w or 0) else bad = bad + #v end
    local ok2, v2, t = pcall(td, i)
    if ok2 and v2 then s = s + v2 + t.y else bad = bad + 1 end
    if pcall(add, i) then s = s + 1 end
    pcall(g, i)
    local k, e = pcall(err, i % 50 == 0 and {} or {y = {z = 2}})
    if k then s = s + e else bad = bad + #e end
    if not pcall(g, i % 7 == 0 and {} or i) then bad = bad + 1 end
  end
  return s, bad
end
for i = 1, 5 do print(f(300 + i)) end
print(coroutine.wrap(function () return f(500) end)())
print(select(2, pcall(f, "x")))
local function yy(x) if x % 30 == 0 then coroutine.yield(x) end return x end
local function h(n) local s = 0 for i = 1, n do local ok, v = pcall(yy, i); s = s + (ok and v or 0) end return s end
local co = coroutine.wrap(h); local r = co(200); while r < 200 do io.write(r, " "); r = co() end print(r)
print(h(100))
local function rec(n) if n == 0 then return 0 end local ok, v = pcall(rec, n - 1); return v + 1 end
for i = 1, 20 do rec(20) end print(rec(150))
local dbg = debug.traceback
local function tb(x) if x == 70 then error(setmetatable({}, {__tostring = function () return dbg("m") end})) end return x end
local function k(n) local s = 0 for i = 1, n do local ok, v = pcall(tb, i); if ok then s = s + v else print(tostring(v)) end end return s end
print(k(60)) print(k(100))
