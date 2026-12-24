-- Tier 2: functions whose beginning is inlined, and whose real call is made
-- from the start when that does not return ('part' in ljit_r_tr.c), and
-- functions that call themselves (tr_upself, tr_callself).
local function P (...) print(...) end

-- 1. what the beginning does before it gives up is done once: stores to
-- parameters, upvalues and fields (points t2.part.param, t2.part.effect)
local up, tab = 0, {n = 0}
local function par (n, b) b = b + 1; if n <= 0 then return b end return par(n - 1, b) + b end
local function eff (n) up = up + 1; if n <= 0 then return up end return eff(n - 1) + 1 end
local function fld (n) tab.n = tab.n + n; if n <= 0 then return tab.n end return fld(n - 1) + 1 end
local function loc (n, b) local x = b; x = x + 1; if n <= 0 then return x end return loc(n - 1, x) + x end
for i = 1, 200 do par(i % 5, i); eff(i % 5); fld(i % 5); loc(i % 5, i) end
P(par(9, 1), eff(9), fld(9), loc(9, 1), up, tab.n)

-- 2. missing and extra arguments (t2.self.args, t2.call.top)
local function mis (n, b) if n <= 0 then return b end local x, y = n, n; return mis(n - 1), x, y end
local function ext (n) local x = n; if x <= 0 then return x end return ext(n - 1, 7, 8) + x end
local function two (n, b) if n <= 0 then return b or 1 end local x = two(n - 1, n, 5); return x + 1 end
local function other (n, b, c) if n <= 0 then return c end local x = other(n - 1, b, n); return two(n, x) + two(n - 1, b) end
for i = 1, 200 do mis(i % 4, 1); ext(i % 4); other(i % 4, 1, 2) end
P(mis(5, 3), ext(5), two(5), other(5, 1, 2))

-- 3. the function becomes another closure of its Proto, and another function,
-- between two calls of an activation (t2.self.fn); by C, which stays in the region
local function maker (k)
  local f, swap
  local function sw (n) if n == swap then f = maker(k + 10) end end
  f = function (n) if n <= 0 then return k end pcall(sw, n) return f(n - 1) * 2 + f(n - 1) + k end
  return f, function (s) swap = s end
end
local f, set = maker(1)
for i = 1, 200 do f(i % 4) end
P(f(5)); set(3); P(f(5), f(5))
local g; g = function (n) if n <= 0 then return 1 end if n == 77 then g = function (m) return m end return g(5) end return g(n - 1) + g(n - 1) end
for i = 1, 200 do g(i % 4) end
P(g(5), g(77), g(4))

-- 4. the upvalue is a local of the running frame, whose slot still has the
-- function: the new value is only noted (t2.self.frame)
local function two5 (n) return 100 + n end
local h, J
h = function (n, j)
  if n <= 0 then return 1 end
  local x, y = h, two5
  pcall(J, j, function () return x end)
  x = y
  local r = h(n - 1, j)
  return r + x(n)
end
J = function (j, c)
  if j then for i = 1, 5 do if debug.getupvalue(h0, i) == "h" then debug.upvaluejoin(h0, i, c, 1) end end end
end
h0 = h
for i = 1, 200 do h(i % 4, false) end
P(h(3, false)); P(h0(3, true))

-- 5. the stack: the same depth at an overflow, and nothing written past its
-- end (t2.self.room, t2.room.self)
local L = {}
for i = 1, 60 do L[i] = "v" .. i end
local vars = "local " .. table.concat(L, ",") .. " = " .. string.rep("n,", 59) .. "n "
local sum = table.concat(L, "+")
local big = load("local big; big = function (n) tick() " .. vars ..
  " if n > 0 then n = big(n - 1) + big(n < 9 and 0 or n % 2) end return n + " .. sum .. " end return big",
  "=big", "t", setmetatable({tick = function () end}, {__index = _G}))()
local lead = load("local lead; lead = function (n) if n <= 0 then return n end " .. vars ..
  " local a = lead(n - 1) local b = lead(n < 30 and n - 25 or 0) return a + b + v60 + v1 end return lead", "=lead")()
for i = 1, 100 do big(i % 4); lead(i % 4) end
local r = 0
for n = 1, 90 do
  r = (r + coroutine.wrap(big)(n % 40 + 1) + coroutine.wrap(lead)(n)) % 1000003
end
P(r)
collectgarbage("stop")  -- (it grows at the same calls)
for _, q in ipairs{big, lead} do
  local t = {}
  for n = 1, 40 do
    local b = collectgarbage("count")
    coroutine.resume(coroutine.create(q), n % 9)
    t[n] = math.tointeger((collectgarbage("count") - b) * 1024)
  end
  P(table.concat(t, " "))
end
collectgarbage("restart")
local depth = 0
local function inf (n) depth = n; if n < 0 then return 0 end return inf(n + 1) + inf(n - 1000000) end
local function inf2 (n) if n < 0 then return n end depth = n; return inf2(n + 1) + 1 end
for _, q in ipairs{inf, inf2} do
  for i = 1, 2 do
    local ok, m = pcall(q, 1); P(ok, (tostring(m):gsub("\n.*", "")), depth)
  end
end

-- 6. 'return f(g(x))' near the end of the stack (t1.tailv.stack)
local function id (...) return ... end
local wide = load("return function (a, b, c) " .. vars:gsub("n", "a") .. " return a + b + v60 + (c or 0) end")()
local function t (a, b) return wide(id(a, b)) end
local function deep (n) if n == 0 then return t(1, 2) end return (deep(n - 1)) + 1 end
r = 0
for k = 1, 3 do for n = 1, 200 do r = r + coroutine.wrap(deep)(n) end end
P(r, t(1, 2), select("#", t(3, 4)))

-- 7. the frames are those of real calls; errors, yields and hooks inside
local fr; fr = function (n, k)
  if n <= 0 then return k(n) end
  return fr(n - 1, k) + n
end
local function zero () return 0 end
for i = 1, 200 do fr(i % 4, zero) end
P((debug.traceback("x"):gsub("\n.*", "")))
fr(3, function (n) print((debug.traceback("t", 1):gsub("%[C%].*", ""))); return 0 end)
P(pcall(fr, 3, function (n) return {} end))
P(pcall(fr, 3, function (n) error("deep") end))
local co = coroutine.wrap(function () return fr(4, function (n) return coroutine.yield(n) end) end)
P(co(), co(5))
local lines = {}
fr(2, function (n)
  debug.sethook(function (e, l) lines[#lines + 1] = e:sub(1, 1) .. (l or "") end, "crl"); return 0
end)
debug.sethook()
P(table.concat(lines, " "))

-- 8. a collection in the first call shrinks the stack, which was larger while
-- an overflow is handled: the second one lacks room, for some of the places
-- that the overflow can have (t2.room.shrink).  'deep' makes CallInfos, without
-- which regions are left before
local bs, bval = {}, {}
for i = 1, 30 do bs[i] = "b" .. i; bval[i] = "n + " .. i end
function COLLECT () collectgarbage() end
local hand = load("local hand; hand = function (n) " ..
  "if n <= 0 then if n == 0 then COLLECT() end return 0 end " ..
  "local a = hand(n - 1) local " .. table.concat(bs, ",") .. " = " ..
  table.concat(bval, ",") .. " local c = hand(-n) return a + c + " ..
  table.concat(bs, "+") .. " end return hand", "=hand")()
for i = 1, 40 do hand(i % 4) end
local function deep (n) if n > 0 then deep(n - 1) end n = 0 end
for i = 61, 160 do L[i] = "v" .. i end
local over = load("local function over (n) local " .. table.concat(L, ",", 1, 150) ..
                  " = n; return over(n + 1) + v1 end return over")()
local res = {}
for k = 1, 160, 10 do  -- (arguments that move the frames above)
  local calls = 0  -- (of the handler: also for an overflow in 'hand')
  xpcall(function (...) return over(1) + select("#", ...) end,
         function () calls = calls + 1; deep(9); return hand(1) end,
         table.unpack(L, 1, k))
  res[#res + 1] = calls
end
P(table.concat(res, " "))
