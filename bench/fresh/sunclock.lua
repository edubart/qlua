-- Sunrise, sunset and twilight tables: low-precision solar position formulas
-- and a bracketing root finder on the altitude of the sun.

local sin, cos, asin, atan2 = math.sin, math.cos, math.asin, math.atan2 or math.atan
local floor, abs = math.floor, math.abs
local RAD = math.pi / 180

-- Days since 2000-01-01 12:00 UT
local function dayNumber(year, month, day)
  if month <= 2 then year, month = year - 1, month + 12 end
  local century = floor(year / 100)
  local julian = floor(365.25 * (year + 4716)) + floor(30.6001 * (month + 1)) + day
    + 2 - century + floor(century / 4) - 1524.5
  return julian - 2451545
end

local function normalize(degrees) return degrees - 360 * floor(degrees / 360) end

-- Right ascension and declination in radians, distance in astronomical units
local function sunPosition(d)
  local meanAnomaly = normalize(357.529 + 0.98560028 * d) * RAD
  local meanLongitude = normalize(280.459 + 0.98564736 * d)
  local longitude = (meanLongitude + 1.915 * sin(meanAnomaly) + 0.020 * sin(2 * meanAnomaly)) * RAD
  local obliquity = (23.439 - 0.00000036 * d) * RAD
  local s = sin(longitude)
  local ascension = atan2(cos(obliquity) * s, cos(longitude))
  local declination = asin(sin(obliquity) * s)
  local distance = 1.00014 - 0.01671 * cos(meanAnomaly) - 0.00014 * cos(2 * meanAnomaly)
  return ascension, declination, distance
end

-- Altitude of the sun in degrees at day number d (with fraction)
local function altitude(d, latitude, longitude)
  local ascension, declination = sunPosition(d)
  local sidereal = normalize(280.46061837 + 360.98564736629 * d + longitude) * RAD
  local hourAngle = sidereal - ascension
  local phi = latitude * RAD
  return asin(sin(phi) * sin(declination) + cos(phi) * cos(declination) * cos(hourAngle)) / RAD
end

-- Brent's method; f(a) and f(b) must have opposite signs
local function findRoot(f, a, b, tolerance)
  local fa, fb = f(a), f(b)
  local c, fc = a, fa
  local d = b - a
  local e = d
  for iteration = 1, 60 do
    if (fb > 0) == (fc > 0) then
      c, fc = a, fa
      d = b - a
      e = d
    end
    if abs(fc) < abs(fb) then
      a, b, c = b, c, b
      fa, fb, fc = fb, fc, fb
    end
    local m = (c - b) / 2
    if abs(m) <= tolerance or fb == 0 then return b, iteration end
    if abs(e) >= tolerance and abs(fa) > abs(fb) then
      local s, p, q = fb / fa, nil, nil
      if a == c then
        p, q = 2 * m * s, 1 - s
      else
        local r, t = fb / fc, fa / fc
        p = s * (2 * m * t * (t - r) - (b - a) * (r - 1))
        q = (t - 1) * (r - 1) * (s - 1)
      end
      if p > 0 then q = -q else p = -p end
      if 2 * p < 3 * m * q - abs(tolerance * q) and 2 * p < abs(e * q) then
        e, d = d, p / q
      else
        d, e = m, m
      end
    else
      d, e = m, m
    end
    a, fa = b, fb
    if abs(d) > tolerance then
      b = b + d
    else
      b = b + (m > 0 and tolerance or -tolerance)
    end
    fb = f(b)
  end
  return b, 60
end

-- Hours (local mean time) at which the sun goes up and down through a given
-- altitude; nil when it does not happen on that day
local function crossings(day, latitude, longitude, limit)
  local midnight = day - longitude / 360
  local function height(hour) return altitude(midnight + hour / 24, latitude, longitude) - limit end
  local rise, set
  local previous = height(0)
  for hour = 2, 24, 2 do
    local current = height(hour)
    if previous < 0 and current >= 0 then
      rise = findRoot(height, hour - 2, hour, 1e-5)
    elseif previous >= 0 and current < 0 then
      set = findRoot(height, hour - 2, hour, 1e-5)
    end
    previous = current
  end
  return rise, set
end

local function clock(hours)
  local minutes = floor(hours * 60 + 0.5)
  return string.format("%02d:%02d", floor(minutes / 60), minutes % 60)
end

local places = {
  { name = "Quito", latitude = -0.18, longitude = -78.47 },
  { name = "Lisbon", latitude = 38.72, longitude = -9.14 },
  { name = "Tromso", latitude = 69.65, longitude = 18.96 },
  { name = "Hobart", latitude = -42.88, longitude = 147.33 },
}

local N = tonumber(arg and arg[1]) or 2500
local first = dayNumber(2024, 1, 1)
local out = {}
for _, place in ipairs(places) do
  local light, twilight, missing = 0, 0, 0
  local longest, longestDay = 0, 0
  for i = 0, N - 1 do
    local day = first + i
    local rise, set = crossings(day, place.latitude, place.longitude, -0.833)
    local dawn, dusk = crossings(day, place.latitude, place.longitude, -6)
    if rise and set then
      light = light + (set - rise)
      if set - rise > longest then longest, longestDay = set - rise, i end
      if dawn and dusk then twilight = twilight + (rise - dawn) + (dusk - set) end
    else
      missing = missing + 1
    end
  end
  out[#out + 1] = string.format("%s=%.3f/%.3f/%d/%s@%d", place.name, light / N, twilight / N,
    missing, clock(longest), longestDay)
end
print("sunclock " .. table.concat(out, " "))
