-- tier 2: fixed-node field access (one table/key check per straight-line
-- span, later accesses to the same slot value load at a fixed node
-- offset): table layouts differ between calls and mid-loop (other key
-- order, other node size), two slots alias one table, the slot is
-- rewritten inside the span (t = t.next), a nil is stored and read back,
-- call-outs rehash the table or move keys between accesses, branches
-- and inner loops merge into the span
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, ",") end
local sqrt = math.sqrt

-- tables with the same keys in other node positions / node sizes
local function body(k, i)
  if k == 1 then return {x = i * 0.5, y = i * 1.5, z = -i, vx = 0.25, vy = 0.5, vz = 0.75, mass = i + 0.5} end
  if k == 2 then local t = {mass = i + 0.5}; t.vz = 0.75; t.vy = 0.5; t.vx = 0.25; t.z = -i; t.y = i * 1.5; t.x = i * 0.5; return t end
  if k == 3 then local t = {x = i * 0.5, y = i * 1.5, z = -i, vx = 0.25, vy = 0.5, vz = 0.75, mass = i + 0.5, a = 1, b = 2, c = 3}; return t end
  if k == 4 then local t = {x = i * 0.5, y = i * 1.5, z = -i, vx = 0.25, vy = 0.5, vz = 0.75}; t.mass = i + 0.5; return t end
  return {x = i, y = i * 1.5, z = -i, vx = 1, vy = 0.5, vz = 0.75, mass = i + 0.5}  -- integers
end
local function mkbodies(n, kf)
  local bs = {}
  for i = 1, n do bs[i] = body(kf(i), i) end
  return bs
end

local function advance(bs, n, dt)
  for i = 1, n do
    local bi = bs[i]
    local bix, biy, biz, bimass = bi.x, bi.y, bi.z, bi.mass
    local bivx, bivy, bivz = bi.vx, bi.vy, bi.vz
    for j = i + 1, n do
      local bj = bs[j]
      local dx, dy, dz = bix - bj.x, biy - bj.y, biz - bj.z
      local d2 = dx * dx + dy * dy + dz * dz + 1
      local mag = dt / (sqrt(d2) * d2)
      local bm = bj.mass * mag
      bivx = bivx - (dx * bm)
      bivy = bivy - (dy * bm)
      bivz = bivz - (dz * bm)
      bm = bimass * mag
      bj.vx = bj.vx + (dx * bm)
      bj.vy = bj.vy + (dy * bm)
      bj.vz = bj.vz + (dz * bm)
    end
    bi.vx = bivx
    bi.vy = bivy
    bi.vz = bivz
    bi.x = bix + dt * bivx
    bi.y = biy + dt * bivy
    bi.z = biz + dt * bivz
  end
end
local function energy(bs)
  local e = 0
  for i = 1, #bs do local b = bs[i]; e = e + b.x + b.y + b.z + b.vx + b.vy + b.vz end
  return string.format("%.10g", e)
end
for _, kf in ipairs{
    function(i) return 1 end, function(i) return 1 end,
    function(i) return (i % 2 == 0) and 2 or 1 end,
    function(i) return i % 5 + 1 end, function(i) return 3 end,
    function(i) return (i == 4) and 4 or 1 end} do
  local bs = mkbodies(6, kf)
  for s = 1, 30 do advance(bs, #bs, 0.01) end
  P("adv", energy(bs))
end

-- two slots alias one table: a store through one is seen by the other
local function alias(t, u, n)
  local s = 0
  for i = 1, n do
    s = s + t.x
    u.x = u.x + 1
    s = s + t.x * 2
    t.x = t.x * 0.5
    s = s + u.x + t.y
  end
  return s
end
for rep = 1, 4 do
  local a = {x = 1.0, y = 2.0}
  local b = (rep % 2 == 0) and a or {y = 3.0, x = 4.0}
  P("alias", alias(a, b, 50), a.x, b.x)
end

-- the slot rewritten inside the span; t = t.next
local function chain(ts, n)
  local s = 0
  for i = 1, n do
    local t = ts[i % 5 + 1]
    s = s + t.v
    t = ts[(i + 1) % 5 + 1]
    s = s + t.v * 3
    t = t.next
    s = s + t.v * 5
    t = t.next
    s = s + t.v * 7
  end
  return s
end
for rep = 1, 3 do
  local ts = {}
  for i = 1, 5 do  -- (other node sizes and positions of 'v')
    local t = {}
    for k = 1, 2 * i do t["e" .. k] = k * 1000.5 end
    t.v = i + 0.5
    ts[i] = t
  end
  for i = 1, 5 do ts[i].next = ts[i % 5 + 1] end
  if rep == 2 then ts[3] = {next = ts[4], v = 30.5} end
  if rep == 3 then ts[2].v = 7 end  -- an integer mid-array
  P("chain", chain(ts, 40))
end

local function chain2(ts, n)
  local s = 0
  for i = 1, n do
    local t = ts[i % 5 + 1]
    s = s + t.v
    t = ts[(i + 1) % 5 + 1]
    s = s + t.v * 3
    t = t.next
    s = s + t.v * 5
    t = t.next
    s = s + t.v * 7
  end
  return s
end
do
local ts = {}
for i = 1, 5 do
  local t = {}
  for k = 1, 2 * i do t["e" .. k] = k * 1000.5 end
  t.v = i + 0.5
  ts[i] = t
end
for i = 1, 5 do ts[i].next = ts[i % 5 + 1] end
P("chain2", chain2(ts, 40))
end

-- nil stored through a slot value, read back at the same node
local function nilrt(t, vs, n)
  local s = 0
  for i = 1, n do
    t.g = vs[i % #vs + 1]
    t.f = t.f + 1
    s = s + t.g + t.f
  end
  return s
end
for rep = 1, 3 do
  local vs = {1.5, 2.5, 3.5, 4.5}
  if rep == 2 then vs[3] = false end
  if rep == 3 then vs = {1, 2, 3} end
  local t = {f = 0.5, g = 0.25}
  P("nilrt", pcall(nilrt, t, vs, 30), t.f, t.g)
end

-- call-outs between accesses: rehash, key removed and reinserted,
-- metatable, a value of another type
local function poke(t, i)
  if i == 10 then for k = 1, 40 do t["k" .. k] = k end end
  if i == 20 then t.y = nil; t.y = 2.25 end
  if i == 25 then for k = 1, 40 do t["k" .. k] = nil end; collectgarbage() end
  if i == 30 then t.y = nil; setmetatable(t, {__index = function() return 0.5 end}) end
  if i == 35 then t.y = "4" end
end
local function cout(t, n)
  local s = 0
  for i = 1, n do
    s = s + t.x + t.y
    poke(t, i)
    s = s + t.x * t.y
    t.x = t.x + 0.125
  end
  return s
end
for rep = 1, 2 do
  local t = {x = 1.5, y = 0.5}
  P("cout", pcall(cout, t, 40), t.x, rawget(t, "y"))
end

-- a branch and an inner loop merge into the span
local function merge(ts, n, c)
  local s = 0
  for i = 1, n do
    local t = ts[1]
    s = s + t.x
    if i % c == 0 then t = ts[2] end
    s = s + t.x + t.y
    for k = 1, 2 do if i % 3 == 0 then t = ts[k + 1] end end
    s = s + t.y * 2
    t.x = t.x + 1
  end
  return s
end
for rep = 1, 3 do
  local ts = {{x = 1.0, y = 2.0}, {y = 5.0, x = 4.0, z = 1}, {x = 7.0, w = 1, y = 8.0}}
  P("merge", merge(ts, 40, rep + 1), ts[1].x, ts[2].x, ts[3].x)
end

for _, l in ipairs(out) do print(l) end
