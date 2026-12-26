-- The check of all items of a loop before it ("VALLOTHER", ljit_s_tm.c): what it finds may
-- be no item yet, since the loop itself adds it, or one of another type, near the start, in
-- the middle or at the end of short and long arrays, upwards and downwards.
local function row(prev, n, k)
  local r = {prev[1] + k}
  for i = 1, n do
    local d = math.min(r[i] + 1, prev[i + 1] + 1, prev[i] + i % 3)
    r[i + 1] = d
  end
  return r
end
for _, k in ipairs {1, 0.5} do
  for _, n in ipairs {1, 3, 7, 8, 9, 31, 40, 100} do
    local p = {}
    for i = 1, n + 1 do p[i] = i end
    for _ = 1, 30 do p = row(p, n, k) end
    print(k, n, p[1], p[n // 2 + 1], p[n + 1], math.type(p[n + 1]))
  end
end

local function sum(t, from, to, step)
  local s = 0
  for i = from, to, step do s = s + t[i] end
  return s
end
local function all(t, n)
  return sum(t, 1, n, 1), sum(t, n, 1, -1), sum(t, 1, n, 2), sum(t, 3, n - 1, 1)
end
for _, n in ipairs {5, 8, 20, 64, 75} do
  for _, other in ipairs {0.25, "7", false} do
    for _, at in ipairs {1, n // 2, n} do
      local t = {}
      for i = 1, n do t[i] = i end
      for _ = 1, 6 do all(t, n) end
      t[at] = other or nil
      for _ = 1, 6 do pcall(all, t, n) end
      print(n, at, other, select(2, pcall(sum, t, 1, n, 1)), select(2, pcall(sum, t, n, 1, -1)))
      t[at] = at
      print(all(t, n))
    end
  end
end
