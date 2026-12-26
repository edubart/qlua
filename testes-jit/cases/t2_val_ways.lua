-- the value compiler: registers for code that not every turn runs, and values in
-- memory that only one of two ways changes ('vregs')
local function lowest (m, n, passes)
  local moved, last = 0, 0.0
  for p = 1, passes do
    for y = 2, n - 1 do
      for x = 2, n - 1 do
        local low, lx, ly = m[y][x], x, y
        for dy = -1, 1 do
          for dx = -1, 1 do
            local h = m[y + dy][x + dx]
            if h < low then low, lx, ly = h, x + dx, y + dy end
          end
        end
        m[ly][lx] = m[ly][lx] + 0.25
        moved = moved + lx * ly - p; last = last + low
      end
    end
  end
  return moved, last
end
local m, s = {}, 7
for y = 1, 12 do
  m[y] = {}
  for x = 1, 12 do s = s * 16807 % 2147483647; m[y][x] = s % 64 / 4 end
end
print(lowest(m, 12, 20))

-- many values in the loop; branches that run always, sometimes, and never
local function many (n, a, b, c, d, e, f, x, y)
  local p, q, r, best, at = 1, 2, 3, 0, 0
  for i = 1, n do
    p = (p + a * i) % 1009; q = (q + b * p) % 1013; r = r + c - (i & d)
    if p > q then best = p; x = x + 0.5
    elseif p == e then best = best + f; at = i; y = y - x end
    if r > 4000 then r = r - 3999; at = at + 1 end
    if i > n then a, b, c = b, c, a end
  end
  return p, q, r, best, at, a, b, c, x, y
end
for i = 1, 4 do print(many(500, i, 3, 11, 7, 5, i + 1, 0.5, 100.0)) end
