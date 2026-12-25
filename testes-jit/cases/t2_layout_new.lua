-- Layout numbers: a table with room for two fields that never got one has no number,
-- whatever its memory held.  Here that was a closure, whose two upvalues, counted at the
-- place of the number, look like layout 2, the one of 'p.o' with four nodes: a region
-- read the fields behind the table's two nodes.
collectgarbage("stop")

local function sum (ps, s)
  for i = 1, #ps do
    local o = ps[i].o
    if o.x then s = s + o.x end
    if o.y then s = s + o.y end
    if o.z then s = s + o.z end
  end
  return s
end
local ps, n = {}, 0
for i = 1, 40 do ps[i] = {o = {x = 0.5, y = 0.25, z = 0.125}} end
for _ = 1, 100 do sum(ps, 0.0) end

local fs, qs, keep = {}, {}, {}
for i = 1, 4000 do fs[i] = function () n = n + 1; return ps end end
for i = 1, 4000 do if i % 8 ~= 0 then fs[i] = nil end end  -- (their pages stay in use)
collectgarbage()
for i = 1, 1000 do
  local t = table.create(0, 2)
  t.u = 1000.5; t.v = 2000.5
  qs[i] = {o = table.create(0, 2)}; keep[i] = t
end
print(pcall(sum, qs, 0.0))
