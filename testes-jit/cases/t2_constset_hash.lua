-- a constant stored under a sparse integer key: the region learns to look in
-- the hash part and stays
-- decide: rejected 0; entries 1069;
local function marks (n)
  local mark, a, b = {}, 1, 2
  for i = 0, 63 do mark[i * 1000003] = false end
  for i = 1, n do
    local id = (i & 63) * 1000003
    if not mark[id] then mark[id] = true else mark[id] = false end
    a = (a * 3 + i) & 0xffff; b = b ~ (a >> 3); a = a + (b & 7)
    b = (b * 5 + a) & 0xffff; a = a ~ (b << 1); b = b + (a & 15)
  end
  local s = 0
  for i = 0, 63 do if mark[i * 1000003] then s = s + i end end
  return a, b, s
end
for r = 1, 3 do print(marks(3000 + r)) end

local function grid (n)
  local cells, s = {}, 0
  for y = -8, 8 do for x = -8, 8 do cells[y * 4096 + x] = 1 end end
  for i = 1, n do
    local x, y = (i & 15) - 8, (i >> 4 & 15) - 8
    local k = y * 4096 + x
    s = (s * 31 + x * y + cells[k] + (s >> 5)) & 0xffffff
    cells[k] = 0
    s = s ~ (s << 3 & 0xffff); s = (s + x * 7) & 0xffffff
  end
  return s, cells[0], cells[-8 * 4096]
end
for r = 1, 3 do print(grid(3000 + r)) end
