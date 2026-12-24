--@ numeric small=250
-- Customer segments by k-means: k-means++ start, several restarts, points as
-- small arrays, and the silhouette on a sample as a measure of quality.
-- Check: the customers are made around 5 known centres well apart, so
-- the best run must put the centres back there (largest distance printed), and
-- the inertia per point must be a little below 3 * 2^2 = 12.

local count = tonumber(arg and arg[1]) or 20000
local K = 5
local RESTARTS = 4
local SPREAD = 2

local Random = {}
Random.__index = Random

function Random.new(seed)
  return setmetatable({state = seed}, Random)
end

function Random:next()
  self.state = self.state * 16807 % 2147483647
  return self.state / 2147483647
end

function Random:normal(mean, sd)
  local u, v = self:next(), self:next()
  return mean + sd * math.sqrt(-2 * math.log(u)) * math.cos(2 * math.pi * v)
end

local rng = Random.new(5)

-- visits a month, basket in tens, years as a customer
local centres = {{2, 3, 1}, {12, 3, 6}, {4, 15, 5}, {14, 14, 12}, {8, 8, 18}}

local points = {}
for i = 1, count do
  local c = centres[i % K + 1]
  points[i] = {rng:normal(c[1], SPREAD), rng:normal(c[2], SPREAD), rng:normal(c[3], SPREAD)}
end

local function distance2(p, q)
  local s = 0
  for d = 1, #p do
    local diff = p[d] - q[d]
    s = s + diff * diff
  end
  return s
end

local function nearest(p, means)
  local best, best_d = 0, math.huge
  for k, m in ipairs(means) do
    local d = distance2(p, m)
    if d < best_d then
      best, best_d = k, d
    end
  end
  return best, best_d
end

-- k-means++: the next start is drawn in proportion to the squared distance
local function choose_start()
  local first = points[math.floor(rng:next() * count) + 1]
  local means = {{first[1], first[2], first[3]}}
  while #means < K do
    local d2, total = {}, 0
    for i, p in ipairs(points) do
      local _, d = nearest(p, means)
      d2[i] = d
      total = total + d
    end
    local target = rng:next() * total
    local i = 1
    while i < count and target > d2[i] do
      target = target - d2[i]
      i = i + 1
    end
    local p = points[i]
    means[#means + 1] = {p[1], p[2], p[3]}
  end
  return means
end

local function kmeans()
  local means = choose_start()
  local label = {}
  local inertia, rounds = 0, 0
  repeat
    rounds = rounds + 1
    local changed = 0
    inertia = 0
    local sums, sizes = {}, {}
    for k = 1, K do sums[k], sizes[k] = {0, 0, 0}, 0 end
    for i, p in ipairs(points) do
      local k, d = nearest(p, means)
      if label[i] ~= k then
        label[i] = k
        changed = changed + 1
      end
      inertia = inertia + d
      sizes[k] = sizes[k] + 1
      for j, x in ipairs(p) do sums[k][j] = sums[k][j] + x end
    end
    for k = 1, K do
      if sizes[k] > 0 then
        for j = 1, 3 do means[k][j] = sums[k][j] / sizes[k] end
      end
    end
  until changed == 0 or rounds == 100
  return {means = means, label = label, inertia = inertia, rounds = rounds}
end

local best, rounds = nil, 0
for _ = 1, RESTARTS do
  local run = kmeans()
  rounds = rounds + run.rounds
  if not best or run.inertia < best.inertia then best = run end
end

-- (b - a) / max(a, b), a: mean distance to its own segment, b: to the next one
local function silhouette(sample)
  local total = 0
  for i = 1, sample do
    local sum, n = {}, {}
    for k = 1, K do sum[k], n[k] = 0, 0 end
    for j = 1, sample do
      if i ~= j then
        local k = best.label[j]
        sum[k] = sum[k] + math.sqrt(distance2(points[i], points[j]))
        n[k] = n[k] + 1
      end
    end
    local own = best.label[i]
    local a, b = sum[own] / n[own], math.huge
    for k = 1, K do
      if k ~= own and n[k] > 0 then b = math.min(b, sum[k] / n[k]) end
    end
    total = total + (b - a) / math.max(a, b)
  end
  return total / sample
end

local off = 0
for _, c in ipairs(centres) do
  local _, d = nearest(c, best.means)
  off = math.max(off, math.sqrt(d))
end

print(string.format("customer_segments %d inertia=%.6f rounds=%d off=%.6f silhouette=%.6f",
  count, best.inertia / count, rounds, off, silhouette(math.min(count, 200))))
