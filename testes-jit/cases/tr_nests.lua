-- regions: gotos and breaks in and out of nests, nests that run no
-- iteration, types that differ per path, vararg functions, frames of up to
-- 195 locals, recursion with the region recompiled while older activations
-- are in it, _ENV as a local and as a changing table.
local function P(...) local t = table.pack(...) for i = 1, t.n do local v = t[i] t[i] = type(v)=="table" and "T" or tostring(v) end print(table.concat(t, " ")) end
local function g1(n, m, z)
  local s, t = 0, 1.5
  local i = 0
  ::top::
  i = i + 1
  for j = 1, m do
    s = s + j * i; s = s ~ j
    if s % 13 == 0 then t = t + 1 goto next end
    for k = j, 1, -1 do
      t = t * 0.5; t = t + k
      if t > z then goto out end
      if k % 5 == 4 then goto next end
      s = s + k
    end
    s = s * 3
    ::next::
    s = s & 0xffffff
  end
  ::out::
  if i < n then goto top end
  return s, t, i
end
for _, z in ipairs{100, 5, 3.5, 0, 1/0, 0/0} do P(g1(50, 20, z)) P(g1(50, 0, z)) P(g1(50, 1, z)) end
local function mt(n, m)       -- types that differ per path and per iteration
  local a, b, c, d = 1, 2.5, 3, 4
  for i = 1, n do
    if i % m == 0 then a = a + 0.5 elseif i % m == 1 then a = math.floor(a) end
    b = a + b; a = b - a; b = b - a
    if i % 7 == 3 then c, d = d, c elseif i % 7 == 4 then c = b elseif i % 7 == 5 then c = i end
    d = d + c; c = c * 1; d = d - i
    while c > 100 do c = c / 2; d = d + 1 end
    repeat d = d - 1; a = a + 1; local q = a * 2 until q > 10
  end
  return a, b, c, d
end
for m = 2, 9 do P(mt(20, m)) P(mt(150, m)) end
-- nested functions as locals; whiles whose condition mixes and/or
local function w(n, x, y) local s, k = 0, 0 while (k < n and s < 1e6) or k < 3 do k = k + 1; s = s + (k % 2 == 0 and x or y); local z = (s > 50 and x) or (k > 5 and y) or k; s = s + z; s = s - (z == x and 1 or 0) end return s, k end
for i = 1, 60 do w(20, 3, 4) end P(w(50, 3, 4)) P(w(50, 3.5, 4)) P(w(50, 3, 4.5)) P(w(0, 1, 2)) P(pcall(w, 50, "3", 4)) P(pcall(w, 50, 3, "x"))
-- vararg functions with loops, calls with open results
local function va(...) local s, n = 0, select("#", ...) for i = 1, n do local x = (select(i, ...)); s = s + x; s = s * 3; s = s ~ i; local a, b = ... s = s + a * (b or 2) end return s, ... end
for i = 1, 30 do va(1, 2, 3, 4, 5, 6, 7, 8) end P(va(1, 2, 3)) P(va(9, 8, 7, 6, 5, 4, 3, 2, 1, 0)) P(pcall(va, 1, 2, 0.5)) P(pcall(va, table.unpack({}, 1, 200)))
local function op(n, t) local s = 0 for i = 1, n do s = s + math.max(table.unpack(t)); s = s * 3 & 0xffff; local a, b, c = table.unpack(t, 1, i % 4); s = s + (c or 10) + (b or 100) + (a or 1000); t[i % 3 + 1] = s & 31 end return s end
for i = 1, 30 do op(50, {1, 2, 3}) end P(op(50, {1, 2, 3}))
-- large frames: 100..249 locals in and around loops
for _, nl in ipairs{60, 120, 180, 195} do for _, ty in ipairs{"i", "i + 0.5", "t"} do
  local src = {"local n, t = ... "} for i = 1, nl do src[#src + 1] = "local v" .. i .. " = " .. i .. " " end
  src[#src + 1] = "for i = 1, n do " for i = 2, nl do src[#src + 1] = ("v%d = v%d + v%d "):format(i, i - 1, (i * 7) % nl + 1) if i % 40 == 0 then src[#src + 1] = ("if i %% %d == 0 then v%d = 1 end "):format(i // 10, i) end end
  src[#src + 1] = "v1 = i % 5 end return v" .. nl .. ", v" .. nl // 2 .. ", v2"
  local f = load(table.concat(src):gsub("v1 = i % 5", "v1 = " .. (ty == "t" and "t[i %% 3 + 1]" or ty)) .. "")
  P(nl, ty, pcall(f, 60, {1, 2.5, 7})) P(nl, ty, pcall(f, 300, {1, 2, 7})) P(pcall(f, 300, {1, 2, "x"})) end end
-- recursion: several activations in the same region, recompiled while they run
local function rec(d, x) local s = x for i = 1, 6 do s = s + i; s = s * 2; s = s - x if i == 3 and d > 0 then s = s + rec(d - 1, d % 3 == 0 and x + 0.5 or x) end s = s + 1 if s > 1e9 then s = s / 1024 // 1 end end return s end
for i = 1, 40 do rec(3, 1) end for d = 1, 30, 4 do P(rec(d, 1)) P(rec(d, 1.5)) end P(pcall(rec, 12, "1")) P(pcall(rec, 12, {}))
local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end P(fib(22)) P(fib(22.0)) P(fib(15.5)) P(pcall(fib, "9"))
local function ack(m, n) if m == 0 then return n + 1 elseif n == 0 then return ack(m - 1, 1) end return ack(m - 1, ack(m, n - 1)) end P(ack(2, 40)) P(ack(2, 9.0)) P(ack(1.0, 9))
-- _ENV games
do local function e(n) local _ENV = {x = 1, y = 2.5} for i = 1, n do x = x + i; y = y * 0.5; x = x ~ 3; if i % 20 == 19 then _ENV = {x = y, y = 3} x = 7 end end return x, y end for i = 1, 20 do e(50) end P(e(77)) end
do local E = {x = 1, k = 0} local f = load("local n = ... for i = 1, n do x = x + i; k = k + x % 7; x = x & 0xfff end return x, k", "=l", "t", E) for i = 1, 50 do f(30) end P(f(30)) E.x = 1.0 P(f(30)) E.x = nil P(pcall(f, 30)) setmetatable(E, {__index = function() return 5 end, __newindex = function(t, k, v) rawset(t, k, v + 1) end}) P(pcall(f, 30)) E.x = nil P(f(30)) debug.setupvalue(f, 1, {x = 10, k = 1.5}) P(f(30)) P(E.x, E.k) end
