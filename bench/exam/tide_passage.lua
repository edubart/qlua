--@ numeric small=36
-- Harmonic tide prediction for a few harbours, high and low waters, tidal streams,
-- and a passage plan which searches the best hour to leave.

local DAYS = tonumber(arg and arg[1]) or 1700
local sin, cos, rad, deg = math.sin, math.cos, math.rad, math.deg

-- speeds of the constituents in degrees per hour
local speed = { M2 = 28.9841042, S2 = 30.0, N2 = 28.4397295, K1 = 15.0410686, O1 = 13.9430356,
                K2 = 30.0821373, P1 = 14.9589314, M4 = 57.9682084 }
local order = { "M2", "S2", "N2", "K1", "O1", "K2", "P1", "M4" }

local harbours = {
  { name = "Skerrow", lat = 50.10, lon = -5.05, z0 = 3.10,
    M2 = {1.75, 137}, S2 = {0.60, 181}, N2 = {0.34, 118}, K1 = {0.06, 110}, O1 = {0.05, 340}, K2 = {0.17, 178}, P1 = {0.02, 105}, M4 = {0.11, 140} },
  { name = "Port Anvil", lat = 49.65, lon = -1.62, z0 = 3.85,
    M2 = {1.87, 229}, S2 = {0.69, 273}, N2 = {0.36, 211}, K1 = {0.09, 105}, O1 = {0.07, 352}, K2 = {0.20, 271}, P1 = {0.03, 101}, M4 = {0.15, 3} },
  { name = "Gullhaven", lat = 50.72, lon = -1.98, z0 = 1.60,
    M2 = {0.42, 278}, S2 = {0.12, 303}, N2 = {0.09, 266}, K1 = {0.09, 105}, O1 = {0.05, 350}, K2 = {0.03, 299}, P1 = {0.03, 108}, M4 = {0.18, 41} },
}

local function height(h, t)
  local sum = h.z0
  for i = 1, #order do
    local name = order[i]
    local c = h[name]
    sum = sum + c[1] * cos(rad(speed[name] * t - c[2]))
  end
  return sum
end

-- golden section on the sign of the slope would do, but three-point parabola is enough
local function refine(h, t, step)
  for _ = 1, 3 do
    local a, b, c = height(h, t - step), height(h, t), height(h, t + step)
    local d = a - 2 * b + c
    if d == 0 then break end
    t = t + step * 0.5 * (a - c) / d
    step = step / 4
  end
  return t, height(h, t)
end

local function extremes(h, hours)
  local list = {}
  local step = 0.25
  local prev, cur = height(h, -step), height(h, 0)
  local t = 0
  while t < hours do
    local nxt = height(h, t + step)
    if cur > prev and cur >= nxt then
      local at, level = refine(h, t, step)
      list[#list + 1] = { kind = "HW", t = at, level = level }
    elseif cur < prev and cur <= nxt then
      local at, level = refine(h, t, step)
      list[#list + 1] = { kind = "LW", t = at, level = level }
    end
    prev, cur = cur, nxt
    t = t + step
  end
  return list
end

local function summary(list)
  local stats = { HW = { n = 0, sum = 0, max = -99 }, LW = { n = 0, sum = 0, min = 99 }, range = 0 }
  local last
  for _, e in ipairs(list) do
    local s = stats[e.kind]
    s.n = s.n + 1
    s.sum = s.sum + e.level
    if e.kind == "HW" then
      s.max = math.max(s.max, e.level)
    else
      s.min = math.min(s.min, e.level)
    end
    if last and last.kind ~= e.kind then
      stats.range = math.max(stats.range, math.abs(e.level - last.level))
    end
    last = e
  end
  return stats
end

-- distance in nautical miles and initial bearing
local function greatCircle(lat1, lon1, lat2, lon2)
  local a1, a2, dl = rad(lat1), rad(lat2), rad(lon2 - lon1)
  local c = math.sin(a1) * sin(a2) + cos(a1) * cos(a2) * cos(dl)
  local dist = deg(math.acos(math.min(1, c))) * 60
  local y = sin(dl) * cos(a2)
  local x = cos(a1) * sin(a2) - sin(a1) * cos(a2) * cos(dl)
  return dist, (deg(math.atan(y / (x + 1e-12))) + (x < 0 and 180 or 0)) % 360
end

-- tidal stream (east, north) in knots, following the nearest harbour
local function stream(lat, lon, t)
  local best, bestd
  for i = 1, #harbours do
    local h = harbours[i]
    local d = (h.lat - lat) ^ 2 + ((h.lon - lon) * 0.64) ^ 2
    if not bestd or d < bestd then best, bestd = h, d end
  end
  local rate = (height(best, t + 0.5) - height(best, t - 0.5)) * 1.9 / (1 + bestd)
  return rate * 0.94, rate * 0.34
end

local function sail(from, to, start, boatSpeed)
  local lat, lon, t = from.lat, from.lon, start
  local dt, xmax = 1 / 6, 0
  for _ = 1, 600 do
    local dist, brg = greatCircle(lat, lon, to.lat, to.lon)
    if dist < boatSpeed * dt then
      return t + dist / boatSpeed - start, xmax
    end
    local e, n = stream(lat, lon, t)
    -- steer to cancel the cross component
    local b = rad(brg)
    local cross = e * cos(b) - n * sin(b)
    local corr = math.asin(math.max(-0.9, math.min(0.9, -cross / boatSpeed)))
    xmax = math.max(xmax, math.abs(deg(corr)))
    local ve = boatSpeed * sin(b + corr) + e
    local vn = boatSpeed * cos(b + corr) + n
    lat = lat + vn * dt / 60
    lon = lon + ve * dt / 60 / cos(rad(lat))
    t = t + dt
  end
  return nil
end

local check = 0
for _, h in ipairs(harbours) do
  local s = summary(extremes(h, DAYS * 24))
  print(string.format("%-10s HW %d mean %.3f max %.3f  LW %d mean %.3f min %.3f  range %.3f", h.name,
    s.HW.n, s.HW.sum / s.HW.n, s.HW.max, s.LW.n, s.LW.sum / s.LW.n, s.LW.min, s.range))
  check = check + s.HW.sum + s.LW.sum * 2 + s.range
end

local boat = { name = "Kittiwake", knots = 5.5, draught = 1.8 }
local plans = 0
for day = 1, math.max(1, math.floor(DAYS / 30)) do
  local best
  for hour = 0, 23, 3 do
    local start = day * 24 + hour
    if height(harbours[1], start) > boat.draught + 0.5 then
      local took, corr = sail(harbours[1], harbours[3], start, boat.knots)
      if took and height(harbours[3], start + took) > boat.draught * 0.6 then
        plans = plans + 1
        check = check + took + corr
        if not best or took < best.took then best = { hour = hour, took = took, corr = corr } end
      end
    end
  end
  if best and day <= 2 then
    print(string.format("%s day %d: leave %02d:00, %.2f h, max correction %.1f", boat.name, day, best.hour, best.took, best.corr))
  end
end
print(string.format("%d plans, checksum %.6f", plans, check))
