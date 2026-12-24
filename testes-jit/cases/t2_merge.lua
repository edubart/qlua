-- tier 2, merged call-outs + inlined calls: things a call-out does to the
-- state an inlined call (or a cached register) depends on, mid-loop:
-- hooks set inside a call-out, the callee replaced (upvalue, local via
-- debug.setlocal, Proto freed and its address reused), errors with
-- handlers reading locals, yields, GC and stack reallocation in
-- call-outs, argument and field types changing mid-loop, metatables
-- appearing mid-loop, integer edge cases in inlined bodies
-- decide: entries 48753; deopts 6798;
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, ",") end
local N = 300
local S0 = 1.0  -- loop start: float loops fit the registers better

local function A(i, j) local ij = i + j - 1; return 1.0 / (ij * (ij - 1) * 0.5 + i) end
local function B(i, j) return 2.0 / (i + j) end
local function I(i, j) return i * 3 - j end
local F = A

-- 1. a call-out sets a call hook; the inlined call that follows in the
-- same iteration must be seen by the hook
local hcount = 0
local function hk() hcount = hcount + 1 end
local function S(i)
  if i == 50 then debug.sethook(hk, "c") elseif i == 80 then debug.sethook() end
  if i == 120 then debug.sethook(hk, "l") elseif i == 125 then debug.sethook() end
  if i == 200 then debug.sethook(hk, "", 7) elseif i == 230 then debug.sethook() end
end
local function hookloop(n)
  local a = 0.0
  for i = S0, n do
    S(i)
    a = a + F(i, 2)
  end
  return a
end
for rep = 1, 3 do S0 = (rep % 2 == 1) and 1.0 or 1; hcount = 0; P("hook", hookloop(N), hcount) end

-- 2. the callee replaced by a call-out between iterations
local mtc = setmetatable({}, {__call = function(self, x, y) return x - y end})
local function R(i)
  if i % 37 == 0 then F = B elseif i % 37 == 5 then F = A
  elseif i == 111 then F = I elseif i == 150 then F = math.max
  elseif i == 190 then F = mtc elseif i == 260 then F = "nope" end
end
local function reploop(n, x)
  local a = 0
  for i = S0, n do
    a = a + F(i, x)
    R(i)
  end
  return a
end
for rep = 1, 3 do S0 = (rep % 2 == 1) and 1.0 or 1; F = A; P("repl", pcall(reploop, N, 2)); F = A; P("repl2", pcall(reploop, 100, 2.5)) end

-- 3. the local holding the callee changed through debug.setlocal
local function SL(i, v)
  if i % 41 == 0 then
    local k = 1
    while true do
      local name = debug.getlocal(2, k)
      if name == nil then break end
      if name == "f" then debug.setlocal(2, k, v) end
      k = k + 1
    end
  end
end
local function slloop(n)
  local f = A
  local a = 0.0
  for i = S0, n do
    a = a + f(i, 3)
    SL(i, (i // 41) % 2 == 0 and B or A)
  end
  return a
end
for rep = 1, 3 do S0 = (rep % 2 == 1) and 1.0 or 1; P("setlocal", slloop(N)) end

-- 4. the inlined Proto freed in a call-out, a new one (maybe at the same
-- address) put in its place
local src1 = "return function(a, b) return a + b * 2 end"
local src2 = "return function(a, b) return a - b * 2 end"
local G = load(src1)()
local function swap(i)
  if i % 50 == 25 then
    G = nil
    collectgarbage(); collectgarbage()
    G = load((i // 50) % 2 == 0 and src2 or src1)()
  end
end
local function abaloop(n)
  local a = 0
  for i = S0, n do
    a = a + G(i, 1)
    swap(i)
  end
  return a
end
for rep = 1, 3 do S0 = (rep % 2 == 1) and 1.0 or 1; P("aba", abaloop(N)) end

-- 5. an error inside a call-out after inlined calls; the handler reads
-- the locals of the looping function
local function E(i, lim) if i == lim then error("boom " .. i) end end
local function errloop(n, lim)
  local a, b = 0, 0.5
  for i = S0, n do
    a = a + I(i, 1)
    b = b + A(i, 2)
    E(i, lim)
  end
  return a, b
end
local function handler(m)
  local t = {m}
  for k = 1, 4 do
    local name, v = debug.getlocal(2 + 1, k)
    if name then t[#t + 1] = name .. "=" .. tostring(v) end
  end
  return table.concat(t, " ")
end
for rep = 1, 3 do S0 = (rep % 2 == 1) and 1.0 or 1; P("err", xpcall(errloop, handler, N, 100 + rep)) end

-- 6. yields inside call-outs, inlined calls around them
local function yl(n)
  local a = 0
  for i = S0, n do
    a = a + I(i, 2)
    if i % 17 == 0 then coroutine.yield(a) end
    a = a + I(a & 1023, i)
  end
  return a
end
for rep = 1, 2 do S0 = (rep % 2 == 1) and 1.0 or 1
  local co = coroutine.create(yl)
  local ok, r = coroutine.resume(co, N)
  local k = 0
  while coroutine.status(co) == "suspended" do
    ok, r = coroutine.resume(co); k = k + 1
  end
  P("yield", r, k)
end

-- 7. GC and deep recursion (stack reallocation) inside call-outs
local function deep(k) if k == 0 then return 0 end; local x, y, z = k, k, k; return 1 + deep(k - 1) + (x - y) * z end
local function gcco(i)
  if i % 30 == 0 then collectgarbage("step", 0) end
  if i % 70 == 0 then return deep(3000) end
  return 0
end
local function gcloop(n)
  local a, b = 0, 0.0
  for i = S0, n do
    a = a + gcco(i) + I(i, 5)
    b = b + A(i, 1)
  end
  return a, b
end
for rep = 1, 3 do S0 = (rep % 2 == 1) and 1.0 or 1; P("gc", gcloop(N)) end

-- 8. argument types changing mid-loop (elements, call-out results)
local tv = {}
local function mkt() for i = 1, N do tv[i] = i end end
local function chg(i)
  if i == 60 then tv[80] = 0.5 end
  if i == 90 then tv[100] = "7" end
  if i == 120 then tv[130] = 2^53 end
  if i == 150 then tv[160] = math.maxinteger end
  return i % 3 == 0 and 1.5 or 1
end
local function argloop(n, f)
  local a = 0
  for i = S0, n do
    local w = chg(i)
    a = a + f(tv[i], w)
  end
  return a
end
for rep = 1, 3 do S0 = (rep % 2 == 1) and 1.0 or 1; mkt(); P("args", pcall(argloop, N, I)); mkt(); P("argsA", pcall(argloop, N, A)) end

-- 9. fields removed / added / rehashed, metatables appearing mid-loop
local function fl(n, o)
  local a = 0
  for i = S0, n do
    o.x = (o.x or 0) + I(i, 1)
    if i == 40 then o.x = nil end
    if i == 60 then for k = 1, 64 do o["k" .. k] = k end end
    if i == 90 then setmetatable(o, {__index = function() return 0.25 end}) ; o.x = nil end
    if i == 120 then setmetatable(o, {__newindex = function(t, k, v) rawset(t, k, v * 2) end}); o.x = nil end
    a = a + o.x
  end
  return a, o.x
end
for rep = 1, 3 do S0 = (rep % 2 == 1) and 1.0 or 1; P("fields", pcall(fl, 200, {})) end

-- 10. integer edge cases in inlined bodies
local MX, MN = math.maxinteger, math.mininteger
local function w1(x, y) return x + y end
local function w2(x, y) return x * y end
local function w3(x, y) return x << y end
local function w4(x, y) return x >> y end
local function w5(x, y) return x // 7 + x % -3 end
local function w6(x, y) return -x - y end
local function w7(x, y) return x / y end
local function edgeloop(f, x, n)
  local a = 0
  for i = 1, n do a = a ~ (f(x, i - 32) | 0) end
  return a
end
local function edgeflt(f, x, n)
  local a = 0.0
  for i = 1, n do a = a + f(x, i - 32) end
  return a
end
for rep = 1, 2 do
  P("edge", edgeloop(w1, MX, 100), edgeloop(w2, MX, 100), edgeloop(w3, 1, 100), edgeloop(w4, MN, 100))
  P("edge2", edgeloop(w5, MN, 100), edgeloop(w6, MN, 100), edgeflt(w7, 1, 100), edgeflt(w7, -0.0, 100))
  P("edge3", pcall(edgeloop, w7, 1, 100), pcall(edgeloop, w3, 2.5, 100))
end

-- 11. a callee whose frame is above the caller's, with a call-out that
-- grows the stack before it each iteration
local function bigf(x, y)
  local a, b, c, d, e, f, g, h = x + 1, x + 2, x + 3, y + 4, y + 5, x * y, x - y, y - x
  return a * b + c * d - e * f + g * h
end
local function bigloop(n)
  local a = 0
  for i = S0, n do
    if i % 13 == 0 then deep(i) end
    a = a + bigf(i, i & 7)
  end
  return a
end
for rep = 1, 3 do S0 = (rep % 2 == 1) and 1.0 or 1; P("big", bigloop(N)) end

print(table.concat(out, "\n"))
