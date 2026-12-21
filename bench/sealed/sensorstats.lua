-- Statistics of irregular sensor readings: outlier removal by median absolute
-- deviation, cubic-spline resampling, trend, smoothing and correlations.

local floor, sqrt, abs = math.floor, math.sqrt, math.abs

local function sum(xs)
  local total, lost = 0, 0            -- Kahan summation
  for i = 1, #xs do
    local y = xs[i] - lost
    local t = total + y
    lost = (t - total) - y
    total = t
  end
  return total
end

local function mean(xs) return sum(xs) / #xs end

local function deviation(xs)
  local m, total = mean(xs), 0
  for _, x in ipairs(xs) do total = total + (x - m) ^ 2 end
  return sqrt(total / (#xs - 1))
end

-- k-th smallest value by quickselect; reorders the array
local function kthSmallest(xs, k)
  local low, high = 1, #xs
  while low < high do
    local pivot = xs[floor((low + high) / 2)]
    local i, j = low, high
    while i <= j do
      while xs[i] < pivot do i = i + 1 end
      while xs[j] > pivot do j = j - 1 end
      if i <= j then
        xs[i], xs[j] = xs[j], xs[i]
        i, j = i + 1, j - 1
      end
    end
    if k <= j then high = j elseif k >= i then low = i else break end
  end
  return xs[k]
end

local function map(xs, f)
  local out = {}
  for i = 1, #xs do out[i] = f(xs[i], i) end
  return out
end

local function median(xs)
  local copy = map(xs, function(x) return x end)
  local n = #copy
  local upper = kthSmallest(copy, floor(n / 2) + 1)
  if n % 2 == 1 then return upper end
  return (kthSmallest(copy, n / 2) + upper) / 2
end

local function correlation(xs, ys)
  local mx, my = mean(xs), mean(ys)
  local sxy, sxx, syy = 0, 0, 0
  for i = 1, #xs do
    local dx, dy = xs[i] - mx, ys[i] - my
    sxy, sxx, syy = sxy + dx * dy, sxx + dx * dx, syy + dy * dy
  end
  return sxy / sqrt(sxx * syy)
end

local function autocorrelation(xs, lag)
  local m, top, bottom = mean(xs), 0, 0
  for i = 1, #xs do
    local d = xs[i] - m
    bottom = bottom + d * d
    if i > lag then top = top + d * (xs[i - lag] - m) end
  end
  return top / bottom
end

local function linearFit(xs, ys)
  local slope = correlation(xs, ys) * deviation(ys) / deviation(xs)
  return slope, mean(ys) - slope * mean(xs)
end

local function movingAverage(xs, width)
  local out, window = {}, 0
  for i, x in ipairs(xs) do
    window = window + x
    if i > width then window = window - xs[i - width] end
    out[i] = window / math.min(i, width)
  end
  return out
end

-- Natural cubic spline through the points; returns an evaluation function
local function spline(xs, ys)
  local n = #xs
  local second, u = { 0 }, { 0 }
  for i = 2, n - 1 do
    local ratio = (xs[i] - xs[i - 1]) / (xs[i + 1] - xs[i - 1])
    local p = ratio * second[i - 1] + 2
    second[i] = (ratio - 1) / p
    local bend = (ys[i + 1] - ys[i]) / (xs[i + 1] - xs[i]) - (ys[i] - ys[i - 1]) / (xs[i] - xs[i - 1])
    u[i] = (6 * bend / (xs[i + 1] - xs[i - 1]) - ratio * u[i - 1]) / p
  end
  second[n] = 0
  for i = n - 1, 1, -1 do second[i] = second[i] * second[i + 1] + u[i] end
  return function(x)
    local low, high = 1, n
    while high - low > 1 do
      local middle = floor((low + high) / 2)
      if xs[middle] > x then high = middle else low = middle end
    end
    local h = xs[high] - xs[low]
    local a, b = (xs[high] - x) / h, (x - xs[low]) / h
    return a * ys[low] + b * ys[high]
      + ((a ^ 3 - a) * second[low] + (b ^ 3 - b) * second[high]) * h * h / 6
  end
end

-- Drops readings further than 'limit' robust deviations from the median
local function clean(times, values, limit)
  local center = median(values)
  local spread = 1.4826 * median(map(values, function(v) return abs(v - center) end))
  local t, v = {}, {}
  for i, value in ipairs(values) do
    if abs(value - center) <= limit * spread then
      t[#t + 1], v[#v + 1] = times[i], value
    end
  end
  return t, v
end

local seed = 90210
local function random()
  seed = seed * 16807 % 2147483647
  return seed / 2147483647
end

-- Temperature with a daily cycle and slow drift, sampled at uneven intervals
local function readings(count, phase)
  local times, values, t = {}, {}, 0
  for i = 1, count do
    t = t + 0.02 + 0.06 * random()
    times[i] = t
    values[i] = 15 + 6 * math.sin((t + phase) * math.pi / 12) + 0.01 * t + (random() - 0.5)
    if random() < 0.01 then values[i] = values[i] + 80 * (random() - 0.5) end
  end
  return times, values
end

local STEP = 0.1
local function analyse(count, phase)
  local times, values = readings(count, phase)
  times, values = clean(times, values, 6)
  local at = spline(times, values)
  local grid, hours = {}, {}
  for i = 1, floor((times[#times] - times[1]) / STEP) do
    hours[i] = times[1] + i * STEP
    grid[i] = at(hours[i])
  end
  local smooth = movingAverage(grid, 15)
  local slope, start = linearFit(hours, smooth)
  local residuals = map(smooth, function(x, i) return x - start - slope * hours[i] end)
  return { series = smooth, kept = #values, slope = slope, median = median(grid),
           deviation = deviation(residuals), daily = autocorrelation(residuals, 240) }
end

local N = tonumber(arg and arg[1]) or 56
local kept, slope, middle, spread, daily, related = 0, 0, 0, 0, 0, 0
local previous
for run = 1, N do
  local r = analyse(6000, run % 6)
  kept, slope, middle = kept + r.kept, slope + r.slope, middle + r.median
  spread, daily = spread + r.deviation, daily + r.daily
  if previous then
    local n = math.min(#previous, #r.series)
    local function first(xs) return map(xs, function(x, i) return i <= n and x or nil end) end
    related = related + correlation(first(previous), first(r.series))
  end
  previous = r.series
end
print(string.format("sensorstats kept=%d slope=%.6f median=%.5f deviation=%.5f daily=%.5f related=%.5f",
  kept, slope / N, middle / N, spread / N, daily / N, related / (N - 1)))
