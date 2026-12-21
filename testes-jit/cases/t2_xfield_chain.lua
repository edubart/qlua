-- tier 2, fixed-node fields: the table slot rewritten inside a span ('t = t.next')
-- with tables whose key 'v' sits at other node offsets (other node sizes)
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
local ts = {}
for i = 1, 5 do
  local t = {}
  for k = 1, 2 * i do t["e" .. k] = k * 1000.5 end
  t.v = i + 0.5
  ts[i] = t
end
for i = 1, 5 do ts[i].next = ts[i % 5 + 1] end
for rep = 1, 3 do print(chain(ts, 40 + rep)) end
