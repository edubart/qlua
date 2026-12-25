--@ numeric small=1
-- Parallel beam tomography: project a phantom of ellipses, add detector noise,
-- and rebuild the picture by algebraic reconstruction (one ray at a time).

local SWEEPS = tonumber(arg and arg[1]) or 22
local SIZE = 64
local VIEWS = 48
local DETECTORS = 91

local phantom = {
  -- density, half axes, centre, angle in degrees
  { 1.00, 0.69, 0.92, 0.00, 0.000, 0 },
  { -0.80, 0.66, 0.87, 0.00, -0.018, 0 },
  { -0.20, 0.11, 0.31, 0.22, 0.000, -18 },
  { -0.20, 0.16, 0.41, -0.22, 0.000, 18 },
  { 0.10, 0.21, 0.25, 0.00, 0.350, 0 },
  { 0.25, 0.08, 0.08, 0.05, -0.300, 0 },
}

-- exact line integral through one ellipse
local function chord(e, theta, s)
  local phi = theta - math.rad(e[6])
  local a2 = (e[2] * math.cos(phi)) ^ 2 + (e[3] * math.sin(phi)) ^ 2
  local d = s - (e[4] * math.cos(theta) + e[5] * math.sin(theta))
  if d * d >= a2 then return 0 end
  return 2 * e[1] * e[2] * e[3] * math.sqrt(a2 - d * d) / a2
end

local seed = 2024
local function gauss()
  local s = 0
  for _ = 1, 6 do
    seed = (seed * 16807) % 2147483647
    s = s + seed / 2147483647
  end
  return (s - 3) * 1.4142
end

-- cells crossed by the ray x cos + y sin = s, with the length in each of them
local function trace(theta, s)
  local c, sn = math.cos(theta), math.sin(theta)
  local px, py = s * c, s * sn     -- nearest point to the origin
  local dx, dy = -sn, c
  local t0, t1 = -10, 10
  if math.abs(dx) > 1e-9 then
    local a, b = (-1 - px) / dx, (1 - px) / dx
    if a > b then a, b = b, a end
    t0, t1 = math.max(t0, a), math.min(t1, b)
  elseif math.abs(px) >= 1 then
    return nil
  end
  if math.abs(dy) > 1e-9 then
    local a, b = (-1 - py) / dy, (1 - py) / dy
    if a > b then a, b = b, a end
    t0, t1 = math.max(t0, a), math.min(t1, b)
  elseif math.abs(py) >= 1 then
    return nil
  end
  if t1 - t0 < 1e-6 then return nil end

  local cell = 2 / SIZE
  local cuts = { t0 }
  local function cross(p, d)
    if math.abs(d) < 1e-9 then return end
    for k = 1, SIZE - 1 do
      local t = (-1 + k * cell - p) / d
      if t > t0 and t < t1 then cuts[#cuts + 1] = t end
    end
  end
  cross(px, dx)
  cross(py, dy)
  cuts[#cuts + 1] = t1
  table.sort(cuts)

  local ray = { index = {}, len = {}, norm = 0 }
  for i = 2, #cuts do
    local len = cuts[i] - cuts[i - 1]
    if len > 1e-9 then
      local mid = (cuts[i] + cuts[i - 1]) / 2
      local ix = math.floor((px + mid * dx + 1) / cell)
      local iy = math.floor((py + mid * dy + 1) / cell)
      if ix >= 0 and ix < SIZE and iy >= 0 and iy < SIZE then
        local n = #ray.index + 1
        ray.index[n] = iy * SIZE + ix + 1
        ray.len[n] = len
        ray.norm = ray.norm + len * len
      end
    end
  end
  return ray.norm > 0 and ray or nil
end

local function acquire()
  local rays = {}
  for v = 0, VIEWS - 1 do
    -- visiting the angles in a scattered order converges faster
    local theta = math.pi * ((v * 13) % VIEWS) / VIEWS
    for d = 1, DETECTORS do
      local s = ((d - 0.5) / DETECTORS * 2 - 1) * 1.05
      local ray = trace(theta, s)
      if ray then
        local sum = 0
        for _, e in ipairs(phantom) do sum = sum + chord(e, theta, s) end
        ray.value = math.max(0, sum + 0.004 * gauss())
        rays[#rays + 1] = ray
      end
    end
  end
  return rays
end

local function sweep(image, rays, relax)
  local residual = 0
  for r = 1, #rays do
    local ray = rays[r]
    local index, len = ray.index, ray.len
    local sum = 0
    for i = 1, #index do sum = sum + image[index[i]] * len[i] end
    local diff = ray.value - sum
    residual = residual + diff * diff
    local f = relax * diff / ray.norm
    for i = 1, #index do
      local k = index[i]
      local v = image[k] + f * len[i]
      if v < 0 then v = 0 end
      image[k] = v
    end
  end
  return math.sqrt(residual / #rays)
end

local function truth()
  local img = {}
  for iy = 0, SIZE - 1 do
    for ix = 0, SIZE - 1 do
      local x, y = (ix + 0.5) / SIZE * 2 - 1, (iy + 0.5) / SIZE * 2 - 1
      local v = 0
      for _, e in ipairs(phantom) do
        local a = math.rad(e[6])
        local u = (x - e[4]) * math.cos(a) + (y - e[5]) * math.sin(a)
        local w = (y - e[5]) * math.cos(a) - (x - e[4]) * math.sin(a)
        if (u / e[2]) ^ 2 + (w / e[3]) ^ 2 <= 1 then v = v + e[1] end
      end
      img[#img + 1] = v
    end
  end
  return img
end

local function rms(a, b)
  local s = 0
  for i = 1, #a do s = s + (a[i] - b[i]) ^ 2 end
  return math.sqrt(s / #a)
end

local rays = acquire()
local image, reference = {}, truth()
for i = 1, SIZE * SIZE do image[i] = 0 end
local relax, last = 0.6, 0
for i = 1, SWEEPS do
  last = sweep(image, rays, relax)
  relax = relax * 0.93
  if i == 1 then print(string.format("first sweep: residual %.6f, error %.6f", last, rms(image, reference))) end
end
local sum = 0
for i = 1, #image do sum = sum + image[i] * (i % 17) end
print(string.format("%d rays, residual %.6f, error %.6f", #rays, last, rms(image, reference)))
print(string.format("checksum %.6f", sum))
