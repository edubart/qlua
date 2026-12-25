--@ numeric small=7000
-- Statistics over large sensor logs: running moments, histogram, exact
-- quantiles by quickselect, correlation between channels and moving averages.
local n = tonumber(arg and arg[1]) or 420000

local sqrt, floor, log, cos, sin, pi = math.sqrt, math.floor, math.log, math.cos, math.sin, math.pi

local M = {}

local function generator(seed)
  return function()
    seed = seed * 16807 % 2147483647
    return seed / 2147483647
  end
end

function M.generate(count)
  local rand = generator(31337)
  local temperature, humidity = {}, {}
  for i = 1, count do
    local radius = sqrt(-2 * log(rand()))
    local angle = 2 * pi * rand()
    local g1, g2 = radius * cos(angle), radius * sin(angle)
    local t = 20 + 6 * sin(i / 5000) + 1.5 * g1
    temperature[i] = t
    humidity[i] = 90 - 1.8 * t + 2.5 * g2
  end
  return temperature, humidity
end

function M.moments(xs)
  local mean, m2, m3, m4 = 0.0, 0.0, 0.0, 0.0
  local lo, hi = math.huge, -math.huge
  for i, x in ipairs(xs) do
    local delta = x - mean
    local dn = delta / i
    local term = delta * dn * (i - 1)
    mean = mean + dn
    m4 = m4 + term * dn * dn * (i * i - 3 * i + 3) + 6 * dn * dn * m2 - 4 * dn * m3
    m3 = m3 + term * dn * (i - 2) - 3 * dn * m2
    m2 = m2 + term
    if x < lo then lo = x end
    if x > hi then hi = x end
  end
  local count = #xs
  return {
    count = count, mean = mean, sd = sqrt(m2 / (count - 1)),
    skew = sqrt(count) * m3 / m2 ^ 1.5, kurtosis = count * m4 / (m2 * m2) - 3,
    min = lo, max = hi,
  }
end

function M.histogram(xs, lo, hi, bins)
  local counts = {}
  for b = 1, bins do counts[b] = 0 end
  local scale = bins / (hi - lo)
  for i = 1, #xs do
    local b = floor((xs[i] - lo) * scale) + 1
    if b > bins then b = bins end
    counts[b] = counts[b] + 1
  end
  return counts
end

-- k-th smallest, reorders the array
function M.select(a, k)
  local left, right = 1, #a
  while left < right do
    local pivot = a[floor((left + right) / 2)]
    local i, j = left, right
    repeat
      while a[i] < pivot do i = i + 1 end
      while a[j] > pivot do j = j - 1 end
      if i <= j then
        a[i], a[j] = a[j], a[i]
        i, j = i + 1, j - 1
      end
    until i > j
    if k <= j then right = j
    elseif k >= i then left = i
    else break end
  end
  return a[k]
end

function M.correlation(xs, ys, mx, my)
  local sxy, sxx, syy = 0.0, 0.0, 0.0
  for i = 1, #xs do
    local dx, dy = xs[i] - mx, ys[i] - my
    sxy = sxy + dx * dy
    sxx = sxx + dx * dx
    syy = syy + dy * dy
  end
  return sxy / sqrt(sxx * syy), sxy / sxx
end

function M.smooth(xs, window)
  local out, sum = {}, 0.0
  for i = 1, #xs do
    sum = sum + xs[i]
    if i > window then sum = sum - xs[i - window] end
    out[#out + 1] = sum / math.min(i, window)
  end
  return out
end

local temperature, humidity = M.generate(n)
local summary = {}
for name, series in pairs({ temperature = temperature, humidity = humidity }) do
  local stats = M.moments(series)
  local counts = M.histogram(series, stats.min, stats.max, 64)
  local total, mode = 0, 1
  for b, c in ipairs(counts) do
    total = total + c
    if c > counts[mode] then mode = b end
  end
  if total ~= n then error("histogram lost samples") end

  local scratch = {}
  for i = 1, n do scratch[i] = series[i] end
  local q = {}
  for _, p in ipairs({ 0.01, 0.25, 0.5, 0.75, 0.99 }) do
    local k = floor(p * (n - 1)) + 1
    local value = M.select(scratch, k)
    local below, equal = 0, 0
    for i = 1, n do
      if series[i] < value then below = below + 1
      elseif series[i] == value then equal = equal + 1 end
    end
    if not (below < k and k <= below + equal) then error("wrong quantile") end
    q[#q + 1] = string.format("%.5f", value)
  end
  summary[name] = string.format("%s: mean %.6f sd %.6f skew %.5f kurt %.5f mode bin %d (%d)\n  quantiles %s",
    name, stats.mean, stats.sd, stats.skew, stats.kurtosis, mode, counts[mode], table.concat(q, " "))
  M[name] = stats
end
print(summary.temperature)
print(summary.humidity)

local r, slope = M.correlation(temperature, humidity, M.temperature.mean, M.humidity.mean)
local smooth = M.smooth(temperature, 500)
local peak = M.moments(smooth)
print(string.format("correlation %.6f slope %.6f", r, slope))
print(string.format("smoothed range %.6f .. %.6f", peak.min, peak.max))
