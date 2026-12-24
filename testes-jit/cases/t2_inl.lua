-- tier 2: Lua callees inlined into loop regions under a Proto guard.
-- Callees from upvalues, parameters and slots the loop writes; closures of
-- one Proto with other upvalues; other Protos, C functions and callable
-- tables at the same site; upvalue types that change; errors raised by the
-- callee (messages, tracebacks, dead slots seen by the handler); the slots a
-- call leaves (debug.getlocal on '(temporary)' slots at a hook after the
-- loop).  Every value is printed.
-- dead temporaries only show in functions without debug information, where a
-- region stores them (no slot has a name there)
local function shown (n)
  return n ~= "(temporary)" or debug.getinfo(3, "l").currentline < 0
end
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local function S(v)
  if type(v) == "table" or type(v) == "function" or type(v) == "thread"
  then return type(v) end
  if type(v) ~= "number" then return tostring(v) end
  return (tostring(v):gsub("%-nan", "nan")) .. ":" .. math.type(v)
end
local function SS(...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = S(t[i]) end
  return table.concat(t, " ")
end

-- 1. spectralnorm's A through an upvalue (hoisted guard), both orders
local function A(i, j)
  local ij = i + j - 1
  return 1.0 / (ij * (ij - 1) * 0.5 + i)
end
local function Av(x, n, i)
  local a = 0.0
  for j = 1, n do a = a + x[j] * A(i, j) end
  return a
end
local function Atv(x, n, i)
  local a = 0.0
  for j = 1, n do a = a + x[j] * A(j, i) end
  return a
end
local xs = {}
for i = 1, 12 do xs[i] = i % 3 + 0.5 end
case("Av", function (it) return SS(Av(xs, 12, it), Atv(xs, 12, it)) end)
-- integer arguments that overflow, mixed int/float arguments
local xi = {}
for i = 1, 12 do xi[i] = (i % 2 == 0) and i or i + 0.25 end
case("A mixed", function (it)
  local a = 0
  for j = 1, 12 do a = a + A(xi[j], math.maxinteger - j) end
  return S(a)
end)

-- 2. callee from a parameter (map/reduce), closures of one Proto with
-- different upvalues, another Proto, a C function, a callable table
local function map(t, f)
  local r = {}
  for i = 1, #t do r[i] = f(t[i]) end
  return r
end
local function reduce(t, f, acc)
  for i = 1, #t do acc = f(acc, t[i]) end
  return acc
end
local function mk(k) return function (x) return x * x % 9973 + k end end
local data = {}
for i = 1, 40 do data[i] = (i * 37) % 101 end
case("map", function (it)
  local f = mk(it % 3 == 0 and 2.5 or it)
  local r = map(data, f)
  local g = (it % 5 == 0) and math.abs or
            (it % 7 == 0) and setmetatable({}, {__call = function (_, x)
              return -x end}) or
            (it % 11 == 0) and function (x) return x - 1 end or f
  local r2 = map(data, g)
  return SS(r[1], r[17], r[40], r2[1], r2[40],
            reduce(data, function (a, b) return a + b end, 0),
            reduce(r, function (a, b) return a - b * 2 end, 0.5))
end)

-- 3. callee in a slot the loop writes (guard at every call); it changes
-- between iterations
local function sel(n, f1, f2)
  local s = 0
  for i = 1, n do
    local f = f1
    if i % 4 == 0 then f = f2 end
    s = s + f(i, s % 7)
  end
  return s
end
local function add(a, b) return a + b end
local function sub(a, b) return a - b end
case("sel", function (it)
  return SS(sel(20, add, add), sel(20, add, sub), sel(20, add, mk(1)))
end)

-- 4. upvalue types change; the real call raises the error (restart at
-- the CALL): message, traceback, and the slots the handler sees
local up = 1
local function useup(x) local y = x * 2; local z = y + up; return z end
local function loopup(n)
  local s = 0
  for i = 1, n do s = s + useup(i) end
  return s
end
local function handler(msg)
  local o = {tostring(msg)}
  for lv = 2, 3 do
    local info = debug.getinfo(lv, "nl")
    o[#o + 1] = tostring(info.name) .. ":" .. tostring(info.currentline)
    for k = 1, 8 do
      local n, v = debug.getlocal(lv, k)
      if n == nil then break end
      if n ~= "(temporary)" then o[#o + 1] = n .. "=" .. S(v) end
    end
  end
  return table.concat(o, " ")
end
case("upval", function (it)
  up = (it % 3 == 0) and 0.5 or (it % 17 == 0) and "x" or
       (it % 19 == 0) and {} or it
  return SS(xpcall(loopup, handler, 10))
end)

-- 5. errors in the body: integer division by zero, arithmetic on a
-- table element of the wrong type, indexing a non-table
local function idv(a, b) return a // b end
local function getk(t, i) return t[i] * 2 end
local function loopdiv(t, n, d)
  local s = 0
  for i = 1, n do s = s + idv(t[i], d) + getk(t, i) end
  return s
end
case("errors", function (it)
  local t = {}
  for i = 1, 10 do t[i] = i * 3 end
  if it % 6 == 0 then t[7] = "7" end
  if it % 10 == 0 then t[5] = true end
  local d = (it % 4 == 0) and 0 or (it % 9 == 0) and 0.0 or 2
  local a = table.pack(xpcall(loopdiv, handler, t, 10, d))
  local b = table.pack(xpcall(loopdiv, handler, (it % 13 == 0) and 5 or t, 10, 3))
  return SS(table.unpack(a, 1, a.n)) .. " | " .. SS(table.unpack(b, 1, b.n))
end)

-- 6. caller temporaries above the call's arguments, written before the
-- call in the same iteration (in registers); the callee fails before
-- writing those slots: the error handler sees them in the callee's frame
-- as stock leaves them there
local up2 = 1
local function late(x) local y = x + up2; local z = y * 3; local w = z - 1; return w end
local function deep(n)
  local s = 0
  for i = 1, n do
    local t = (i + 1) * ((i + 2) * ((i + 3) * ((i + 4) * ((i + 5) * (i + 6)))))
    s = s + t % 7 + late(i)
  end
  return s
end
local function handler2(msg)
  local o = {tostring(msg)}
  for k = 1, 4 do  -- (above: stale slots, cleared by GC atomic phases)
    local n, v = debug.getlocal(2, k)
    if shown(n) then o[#o + 1] = tostring(n) .. "=" .. S(v) end
  end
  return table.concat(o, " ")
end
case("deadslots", function (it)
  up2 = (it % 5 == 0) and {} or (it % 7 == 0) and 0.5 or it
  return SS(xpcall(deep, handler2, 8))
end)

-- 7. zero results wanted, zero results returned, one result discarded
local cnt = 0
local function noret(x) local y = x + 1 end
local function one(x) return x * 2 end
local function calls(n)
  local s = 0
  for i = 1, n do noret(i); one(i); s = s + one(i) end
  return s
end
case("nres", function (it) return S(calls(10 + it % 3)) end)

-- 8. the slots a call leaves, seen at a line hook after the loop
-- (temporaries above the caller's locals, inside its frame)
local function leaves(n)
  local s, a, b = 0, 0, 0
  for i = 1, n do s = s + late(i) end
  local o = {}
  debug.sethook(function ()
    for k = 1, 14 do
      local nm, v = debug.getlocal(2, k)
      if nm and shown(nm) then o[#o + 1] = nm .. "=" .. S(v) end
    end
    debug.sethook()
  end, "l")
  a = s
  return table.concat(o, " ")
end
case("leaves", function (it) up2 = it; return leaves(5 + it % 4) end)

-- 9. purity: shapes that must not be inlined (each would differ if it
-- were): one result asked as two; a missing parameter (nil in stock);
-- a store before a restart; a parameter written before a restart; an
-- upvalue that is a local of the caller written in the loop
local up3 = 1
local function one2(x) return x * 2 end
local function two(n)
  local s, c = 0, 0
  for i = 1, n do
    local t = (i + 1) * ((i + 2) * (i + 3))
    local a, b = one2(i)
    s = s + a + t % 5
    c = b
  end
  return s, c
end
local function miss(a, b) local c = a * 2; return c end
local function missing(n)
  local s = 0
  for i = 1, n do
    local t = (i + 1) * ((i + 2) * (i + 3))
    s = s + miss(i) + t % 3
  end
  local o = {}
  debug.sethook(function ()
    for k = 1, 12 do
      local nm, v = debug.getlocal(2, k)
      if nm and shown(nm) then o[#o + 1] = nm .. "=" .. S(v) end
    end
    debug.sethook()
  end, "l")
  s = s + 0
  return s, table.concat(o, " ")
end
local function st(t, i) t[i] = t[i] + 1; return up3 + i end
local function stores(t, n)
  local s = 0
  for i = 1, n do s = s + st(t, i) end
  return s
end
local function pw(x) x = x + 1; return x * up3 end
local function pwl(n)
  local s = 0
  for i = 1, n do s = s + pw(i) end
  return s
end
local function alias(n)
  local k = 0
  local function g(x) return x + k end
  local s = 0
  for i = 1, n do k = i * 3; s = s + g(i) end
  return s
end
case("purity", function (it)
  up3 = (it % 4 == 0) and 0.5 or it
  local t = {}
  for i = 1, 10 do t[i] = i end
  local r1 = SS(stores(t, 10))
  return SS(two(6)) .. " | " .. SS(missing(6)) .. " | " .. r1 .. " " ..
         SS(t[1], t[5], t[10]) .. " | " .. SS(pwl(8)) .. " | " ..
         SS(alias(9))
end)
