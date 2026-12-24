-- Constructors with constant keys copy a template that has the keys already
-- (JitTpl, ljit_emit.h).  Keys without a value must not show: where the later keys
-- go (the order of 'pairs') is that of the same table made by '[k] = v', which has
-- no template.  And what a region knows of such a table is right.
-- decide: rejected 15;

local ka, kb, kc, kd, ke, kf, kg, kh, ki =
  "alpha", "beta", "gamma", "delta", "eps", "zeta", "eta", "theta", "iota"

local function dump (t)
  local r = {}
  for k, v in pairs(t) do
    r[#r + 1] = k .. "=" .. (type(v) == "table" and dump(v) or tostring(v))
  end
  return table.concat(r, " ")
end

-- 'f' does something in the middle: a collection, which kills keys with no value
local T = {
  function (a, b, f) return {alpha = a, beta = b, gamma = f()} end,
  function (a, b, f) return {alpha = a, beta = f(), gamma = b, delta = a, eps = 1} end,
  function (a, b, f)
    return {alpha = a, beta = b, gamma = 1, delta = a, eps = f(), zeta = b,
            eta = a, theta = b or a, iota = b}
  end,
  function (a, b, f)  -- after the constructor, and keys that come twice
    local o = {alpha = a, 1, 2, beta = b, 3}
    o.gamma = f(); o.alpha = b; o.delta = a
    return o
  end,
  function (a, b, f)  -- jumps over a field and into the middle
    local o = b and {alpha = a, beta = b, gamma = 1, delta = 2} or {alpha = 1, beta = a}
    o.gamma = f()
    if a then o.delta = a end
    o.eps = b
    return o
  end,
  function (a, b, f)
    return {alpha = a, beta = {alpha = b, beta = f(), gamma = a}, gamma = b and a,
            delta = not a, eps = a == b}
  end,
}
local U = {
  function (a, b, f) return {[ka] = a, [kb] = b, [kc] = f()} end,
  function (a, b, f) return {[ka] = a, [kb] = f(), [kc] = b, [kd] = a, [ke] = 1} end,
  function (a, b, f)
    return {[ka] = a, [kb] = b, [kc] = 1, [kd] = a, [ke] = f(), [kf] = b,
            [kg] = a, [kh] = b or a, [ki] = b}
  end,
  function (a, b, f)
    local o = {[ka] = a, 1, 2, [kb] = b, 3}
    o[kc] = f(); o[ka] = b; o[kd] = a
    return o
  end,
  function (a, b, f)
    local o = b and {[ka] = a, [kb] = b, [kc] = 1, [kd] = 2} or {[ka] = 1, [kb] = a}
    o[kc] = f()
    if a then o[kd] = a end
    o[ke] = b
    return o
  end,
  function (a, b, f)
    return {[ka] = a, [kb] = {[ka] = b, [kb] = f(), [kc] = a}, [kc] = b and a,
            [kd] = not a, [ke] = a == b}
  end,
}
local function gc () collectgarbage(); return 7 end
local function seven () return 7 end
local function none () end
local bad = 0
for i = 1, 400 do
  local a, b = i % 2 == 1 and i or nil, i % 3 == 1 and i + 0.5 or nil
  local f = i % 5 == 0 and gc or i % 5 == 1 and none or seven
  for k = 1, #T do
    local x, y = T[k](a, b, f), U[k](a, b, f)
    for n = 1, i % 8 do x["new" .. n] = n; y["new" .. n] = n end
    if dump(x) ~= dump(y) then bad = bad + 1; print("order", k, i) end
  end
end
print("other orders", bad)

-- a table that others see is not made anew by a nil at its constructor's pc
local function walk (o)
  local r = {}
  for k, v in pairs(o) do r[#r + 1] = k .. v end
  table.sort(r); return table.concat(r, " ")
end
local function again (n)
  local o = {alpha = 1, beta = 2, gamma = 3}
  local s
  for k = 1, n do
    s = walk(o)
    o.delta = k; o.alpha = nil; o.eps = k
  end
  return s
end
for i = 1, 100 do again(i % 4) end
print(again(1), again(2), again(3))
do
  local n = 0
  for i = 1, 200 do
    local o = {a = 1, b = 2, c = 3, d = 4}
    for k in pairs(o) do o.a = nil; o.b = nil; o.c = nil; o.d = nil; n = n + 1 end
  end
  print(n)
end

-- in loops: types that change, nil at times, fields read again, nested tables
local function points (n, bad)
  local s, last = 0
  for i = 1, n do
    local z = i
    if i % 100 == 99 then z = bad end
    local p = {x = i, y = i + 0.5, z = z, w = {x = i * 2, y = "s"}, k = 1, l = 2.5}
    s = s + p.x + p.y + p.w.x + p.k + p.l + (p.z and 1 or 0)
    p.x = p.y; s = s + p.x
    last = p
  end
  return s, last.w.y, last.x, last.z
end
print(points(1000, 1)); print(points(1000, 1.5)); print(points(1000, "x"))
print(points(3000, nil)); print(points(1000, false))
local function floats (n)  -- registers live over the copy
  local a, b, c, d, e, f, g, i1, i2 = 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5, 1, 2
  local t
  for i = 1, n do
    a = a + 1; b = b + a; c = c - a; d = d + 0.5; e = e * 1.0; f = f + b; g = g - 1
    i1 = i1 + i; i2 = i2 ~ i
    t = {a = a, b = b, c = c, d = d, e = e, f = f, g = g, i1 = i1, i2 = i2}
  end
  return a, b, c, d, e, f, g, i1, i2, t.a, t.b, t.c, t.d, t.e, t.f, t.g, t.i1, t.i2
end
print(floats(2000))

-- items
local function items (n, x, f)
  local t, s = nil, 0
  for i = 1, n do
    t = {i, x, i + 0.5, n = i, {i, i}, f(i)}
    s = s + t[1] + t[3] + t[4][2] + #t[4] + t.n + (t[2] or 0) + (t[5] or 0)
  end
  return s, t[1], t[2], t[3], t[5], t[6]
end
print(items(1000, 1, function (i) return i end))
print(items(1000, nil, function (i) return i, 2, 3 end))
print(items(1000, 2.5, function () end))
local function many (x)
  return {x,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,
    29,30,31,32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47,48,49,50,51,52,x,54,a=x}
end
for i = 1, 300 do many(i) end
print(#many(7), many(8)[53], many(9)[51], many(9).a, #many(nil))

-- names of metamethods, and a collection that falls due in a loop
local n = 0
for i = 1, 300 do
  local mt = {__index = function (_, k) n = n + 1; return k end, x = i}
  local o = setmetatable({y = i}, mt)
  if o.z ~= "z" or o.y ~= i or mt.x ~= i then print("wrong", i) end
end
print(n)
local function garbage (n)
  local t, most = nil, 0
  for i = 1, n do
    t = {a = i, b = t and t.a, i, i}
    if i % 1000 == 0 then most = math.max(most, collectgarbage("count")) end
  end
  return most
end
collectgarbage()
print(garbage(300000) < 8 * collectgarbage("count") + 8000)

-- a float whose copy moves to another register where the table is made: a
-- collection that is due just then needs it in the old one
local function moved (n)
  local s, w = 0.0, 1.5
  for i = 1, n do
    local y, z
    do local x = i * 0.5; y = x end
    local t = {alpha = i, beta = y}
    s = s + y * 2.0 + y * w - y / 4.0 + t.beta
    do local x, v = i * 0.25, i * 0.125; y = v; z = x end
    local u, q = {alpha = i, beta = y}, {gamma = z}
    s = s + y * z + y * w - z / 8.0 + u.beta - q.gamma
  end
  return s
end
for i = 1, 3 do print(moved(3000)) end
