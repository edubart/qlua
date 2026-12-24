-- Layout numbers of tables: a region that has compared the number knows all
-- keys of a table (mutants t2.lid, t2.bkq.tag, t1.newkey.lid).
collectgarbage("stop")

local function sum (ps, s)
  for i = 1, #ps do
    local p = ps[i]
    s = s + p.x
    if p.y then s = s + p.y end
    p.z = p.z + 0.5
  end
  return s
end

local function point (x, y) return {x = x, y = y, z = 0.25} end

local ps = {}
for i = 1, 40 do ps[i] = point(i + 0.5, i * 0.25) end
local s = 0.0
for _ = 1, 60 do s = sum(ps, s) end
print(s)

-- other keys at the places of 'y' and 'z', which are found elsewhere or missing
for i = 1, 40 do
  local q = {x = 1.5, z = 0.25, ["k" .. i] = 1000.5}
  print(i, sum({ps[1], q, ps[2]}, 0.0), q.z)
end

-- 'y' has no value, and a new key takes its place
for i = 1, 40 do
  local q = point(2.5, nil)
  s = sum({ps[1], q}, 0.0)
  q["n" .. i] = 2000.5
  print(i, s, sum({ps[1], q, ps[2]}, 0.0), q.z)
end

-- a field of another type
local q = point(3.5, "7")
print(sum({ps[1], q, ps[2]}, 0.0))
ps[3].x = 5
print(sum(ps, 0.0))
