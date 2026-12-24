-- tier 2: fields with constant keys (GETFIELD/SETFIELD/GETTABUP/SETTABUP)
-- and intrinsic calls (math.sqrt, math.abs) on registers: field types
-- change between calls and mid-loop, keys disappear or become nil,
-- metatables (__index/__newindex) appear, tables are rehashed (node
-- cache invalidated), the object is not a table, globals change type,
-- the intrinsic is replaced
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, ",") end
local sqrt = math.sqrt

local function mk(n, f)
  local bs = {}
  for i = 1, n do bs[i] = {x = f(i), y = f(i) * 2, vx = 0.5, mass = i, s = "s" .. i} end
  return bs
end

-- nbody-like: reads and writes of fields of tables from an array
local function step(bs, n, dt)
  local e = 0
  for j = 1, n do
    local b = bs[j]
    local dx = b.x - 1
    local mag = sqrt(dx * dx + b.y)
    b.vx = b.vx + dx * dt
    b.x = b.x + b.vx * dt
    b.mass = b.mass + 1
    e = e + b.mass * mag
  end
  return e
end

local function dump(bs)
  local t = {}
  for i = 1, #bs do local b = bs[i]; t[#t+1] = tostring(b.x) .. ":" .. tostring(b.vx) .. ":" .. tostring(b.mass) end
  return table.concat(t, " ")
end

for rep = 1, 3 do
  local bs = mk(40, function (i) return i * 0.25 end)
  for k = 1, 5 do P(step(bs, 40, 0.01)) end
  P(dump(bs))
  bs = mk(40, function (i) return i end)  -- integer fields
  for k = 1, 5 do P(step(bs, 40, 0.01)) end
  P(dump(bs))
  bs = mk(40, function (i) return i end)
  bs[20].x = 2.5                           -- one float among ints, mid-loop
  bs[25].mass = 1.5
  for k = 1, 3 do P(step(bs, 40, 1)) end
  P(dump(bs))
  bs = mk(40, function (i) return i * 0.5 end)
  bs[30].vx = nil                          -- key nil: generic path (error)
  P(pcall(step, bs, 40, 0.01))
  bs[30].vx = 1
  bs[31] = setmetatable({x = 1.0, y = 2.0, mass = 3}, {__index = {vx = 7.0},
    __newindex = function (t, k, v) rawset(t, k, v * 10) end})
  P(pcall(step, bs, 40, 0.01)); P(dump(bs))
  bs[32].z1, bs[32].z2, bs[32].z3, bs[32].z4 = 1, 2, 3, 4  -- rehash: node cache stale
  bs[33].x = nil; bs[33].x = 3.5
  P(pcall(step, bs, 40, 0.01)); P(dump(bs))
  bs[34] = 42                              -- not a table
  P(pcall(step, bs, 40, 0.01))
  bs[34] = {x = "10", y = 1, vx = 0.0, mass = 0}  -- string field (arith coercion)
  P(pcall(step, bs, 40, 0.01))
  bs[34] = {x = {}, y = 1, vx = 0.0, mass = 0}
  P(pcall(step, bs, 40, 0.01))
  sqrt = (rep == 2) and function (x) return x end or math.sqrt  -- callee replaced
  P(step(mk(40, function (i) return i * 1.5 end), 40, 0.01))
  sqrt = math.sqrt
end

-- math.sqrt through _ENV, abs; the global 'math' and the intrinsic change
local function norms(t, n)
  local s, a = 0, 0
  for i = 1, n do
    local v = t[i]
    s = s + math.sqrt(v)
    a = a + math.abs(v - 50)
  end
  return s, a
end
local ti, tf = {}, {}
for i = 1, 100 do ti[i] = i; tf[i] = i + 0.5 end
for rep = 1, 3 do
  P(norms(tf, 100)); P(norms(ti, 100))
  tf[60] = 7; P(norms(tf, 100)); tf[60] = 60.5
  tf[70] = -4.0; P(norms(tf, 100)); tf[70] = 70.5
  local m = math
  math = setmetatable({}, {__index = m}); P(norms(tf, 100))
  math = {sqrt = function (x) return -x end, abs = m.abs}; P(norms(tf, 100))
  math = {sqrt = m.abs, abs = m.sqrt}; P(norms(tf, 100))
  math = m
  P(pcall(norms, {1.5, 2.5, "9", 4.5}, 4))
  P(pcall(norms, {1.5, 2.5, {}, 4.5}, 4))
end

-- numeric globals (GETTABUP/SETTABUP), changing type mid-loop
G1, G2 = 0, 0.5
local function glob(n, sw)
  for i = 1, n do
    G1 = G1 + i
    G2 = G2 * 1.0001 + G1
    if i == sw then G1 = G1 + 0.5 end
  end
  return G1, G2
end
for rep = 1, 3 do
  P(glob(100, -1)); P(glob(100, 50))
  G1 = 0; P(glob(100, -1))
  G1 = nil; P(pcall(glob, 10, -1))
  G1 = 0
  local mt = setmetatable(_ENV, nil)
end
G1 = 1; G2 = 2
P(glob(30, -1))
G2 = nil
setmetatable(_ENV, {__newindex = function (t, k, v) rawset(t, k, v) end})
P(pcall(glob, 30, -1))
setmetatable(_ENV, nil)

-- the object slot is a number cached in a register (indexing error)
local function badidx(n)
  local s = 0
  for i = 1, n do
    local t = i
    if i > 50 then s = s + t.x end
    s = s + i
  end
  return s
end
P(pcall(badidx, 100))

-- writes through a field of a table that is itself a field
local cfg = {p = {k = 1.5, n = 2}}
local function nested(n)
  local s = 0
  for i = 1, n do
    local p = cfg.p
    p.k = p.k * 0.5 + i
    p.n = p.n + 1
    s = s + p.k + p.n
  end
  return s
end
for rep = 1, 3 do P(nested(100)); cfg.p = {k = 1, n = 2.5}; P(nested(100)); cfg.p = {n = 1, k = 2, j = 3} end

for _, l in ipairs(out) do print(l) end
