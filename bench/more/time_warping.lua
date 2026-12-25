--@ numeric small=6
-- Dynamic time warping: classify noisy, unevenly stretched signals by their
-- nearest template, with a Sakoe-Chiba band and two rows of the cost table.
local count = tonumber(arg and arg[1]) or 330

local LENGTH, BAND = 128, 14
local INF = math.huge

local seed = 91
local function random()
  seed = seed * 48271 % 2147483647
  return seed / 2147483647
end

local shapes = {
  function(t) return math.sin(2 * math.pi * t) end,
  function(t) return t < 0.5 and 4 * t - 1 or 3 - 4 * t end,
  function(t) return (t > 0.3 and t < 0.6) and 1 or -0.5 end,
  function(t) return math.exp(-3 * t) * math.cos(14 * t) end,
  function(t) return 2 * t - 1 end,
  function(t) return math.sin(2 * math.pi * t * t * 2) end,
}

local function sample(shape, warp, noise)
  local out = {}
  for i = 1, LENGTH do
    local t = (i - 1) / (LENGTH - 1)
    -- monotone time warp keeps the ends fixed
    local u = t + warp * math.sin(math.pi * t) * 0.5 / math.pi
    out[i] = shape(u) + noise * (random() - 0.5)
  end
  return out
end

local prev, curr = {}, {}

local function distance(a, b, cutoff)
  for j = 0, LENGTH do prev[j], curr[j] = INF, INF end
  prev[0] = 0
  for i = 1, LENGTH do
    local lo = math.max(1, i - BAND)
    local hi = math.min(LENGTH, i + BAND)
    curr[lo - 1] = INF
    local ai, rowBest = a[i], INF
    for j = lo, hi do
      local d = ai - b[j]
      local best = prev[j - 1]
      if prev[j] < best then best = prev[j] end
      if curr[j - 1] < best then best = curr[j - 1] end
      local v = d * d + best
      curr[j] = v
      if v < rowBest then rowBest = v end
    end
    if hi < LENGTH then curr[hi + 1] = INF end
    if rowBest > cutoff then return INF end  -- early abandon
    prev, curr = curr, prev
  end
  return prev[LENGTH]
end

local templates = {}
for label, shape in ipairs(shapes) do
  templates[#templates + 1] = { label = label, series = sample(shape, 0, 0) }
  templates[#templates + 1] = { label = label, series = sample(shape, 0.3, 0.1) }
end

local correct, total = 0, 0.0
local confusion = {}
for i = 1, #shapes do
  confusion[i] = {}
  for j = 1, #shapes do confusion[i][j] = 0 end
end

for k = 1, count do
  local label = (k - 1) % #shapes + 1
  local query = sample(shapes[label], random() * 1.6 - 0.8, 0.5 + random() * 3.5)
  local best, bestLabel = INF, nil
  for _, template in ipairs(templates) do
    local d = distance(query, template.series, best)
    if d < best then best, bestLabel = d, template.label end
  end
  total = total + best
  confusion[label][bestLabel] = confusion[label][bestLabel] + 1
  if bestLabel == label then correct = correct + 1 end
end

-- sanity: a series is at distance zero from itself and the measure is symmetric
local x, y = templates[1].series, templates[4].series
if distance(x, x, INF) ~= 0 then error("self distance") end
if math.abs(distance(x, y, INF) - distance(y, x, INF)) > 1e-9 then error("asymmetry") end

print(string.format("queries %d correct %d total cost %.6f", count, correct, total))
for i = 1, #shapes do
  print(table.concat(confusion[i], " "))
end
