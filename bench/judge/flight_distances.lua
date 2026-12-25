--@ numeric small=4
-- Airline route planning on the ellipsoid: geodesic lengths, waypoints on the
-- track, Mercator chart coordinates and fuel figures for a table of
-- airports and a number of made-up regional fields.

local fields = tonumber(arg and arg[1]) or 180

local A, F = 6378137.0, 1 / 298.257223563
local B = A * (1 - F)
local pi, sin, cos, tan = math.pi, math.sin, math.cos, math.tan
local atan2 = math.atan2 or math.atan

local airports = {}
local function airport(code, lat, lon) airports[#airports + 1] = { code = code, lat = lat, lon = lon } end
airport("LIS", 38.774, -9.134)
airport("JFK", 40.640, -73.779)
airport("GRU", -23.432, -46.470)
airport("NRT", 35.765, 140.386)
airport("SYD", -33.946, 151.177)
airport("CPT", -33.965, 18.602)
airport("ANC", 61.174, -149.996)
airport("DXB", 25.253, 55.364)
airport("KEF", 63.985, -22.606)
airport("SIN", 1.350, 103.994)
airport("DEL", 28.567, 77.103)
airport("SCL", -33.393, -70.786)

local seed = 1903
local function between(lo, hi)
  seed = (seed * 16807) % 2147483647
  return lo + (hi - lo) * seed / 2147483647
end
for i = 1, fields do
  airport(string.format("X%02d", i), between(-55, 70), between(-180, 180))
end

local iterationsUsed = 0

-- distance in metres plus initial course in radians
local function inverse(lat1, lon1, lat2, lon2)
  local L = math.rad(lon2 - lon1)
  local U1 = math.atan((1 - F) * tan(math.rad(lat1)))
  local U2 = math.atan((1 - F) * tan(math.rad(lat2)))
  local sU1, cU1, sU2, cU2 = sin(U1), cos(U1), sin(U2), cos(U2)
  local lambda = L
  local sinSigma, cosSigma, sigma, cosSqAlpha, cos2M
  for i = 1, 50 do
    iterationsUsed = iterationsUsed + 1
    local sl, cl = sin(lambda), cos(lambda)
    local p, q = cU2 * sl, cU1 * sU2 - sU1 * cU2 * cl
    sinSigma = math.sqrt(p * p + q * q)
    if sinSigma == 0 then return 0, 0 end
    cosSigma = sU1 * sU2 + cU1 * cU2 * cl
    sigma = atan2(sinSigma, cosSigma)
    local sinAlpha = cU1 * cU2 * sl / sinSigma
    cosSqAlpha = 1 - sinAlpha * sinAlpha
    cos2M = cosSqAlpha > 1e-12 and cosSigma - 2 * sU1 * sU2 / cosSqAlpha or 0
    local C = F / 16 * cosSqAlpha * (4 + F * (4 - 3 * cosSqAlpha))
    local previous = lambda
    lambda = L + (1 - C) * F * sinAlpha *
      (sigma + C * sinSigma * (cos2M + C * cosSigma * (2 * cos2M * cos2M - 1)))
    if math.abs(lambda - previous) < 1e-11 then break end
  end
  local u2 = cosSqAlpha * (A * A - B * B) / (B * B)
  local K1 = 1 + u2 / 16384 * (4096 + u2 * (-768 + u2 * (320 - 175 * u2)))
  local K2 = u2 / 1024 * (256 + u2 * (-128 + u2 * (74 - 47 * u2)))
  local delta = K2 * sinSigma * (cos2M + K2 / 4 * (cosSigma * (2 * cos2M * cos2M - 1)
    - K2 / 6 * cos2M * (4 * sinSigma * sinSigma - 3) * (4 * cos2M * cos2M - 3)))
  local course = atan2(cU2 * sin(lambda), cU1 * sU2 - sU1 * cU2 * cos(lambda))
  return B * K1 * (sigma - delta), course % (2 * pi)
end

local function waypoint(from, to, fraction)
  local p1, l1, p2, l2 = math.rad(from.lat), math.rad(from.lon), math.rad(to.lat), math.rad(to.lon)
  local d = math.acos(sin(p1) * sin(p2) + cos(p1) * cos(p2) * cos(l2 - l1))
  local a, b = sin((1 - fraction) * d) / sin(d), sin(fraction * d) / sin(d)
  local x = a * cos(p1) * cos(l1) + b * cos(p2) * cos(l2)
  local y = a * cos(p1) * sin(l1) + b * cos(p2) * sin(l2)
  local z = a * sin(p1) + b * sin(p2)
  return { lat = math.deg(atan2(z, math.sqrt(x * x + y * y))), lon = math.deg(atan2(y, x)) }
end

local function mercator(p)
  local e = math.sqrt(F * (2 - F))
  local phi = math.rad(p.lat)
  local s = e * sin(phi)
  local y = math.log(tan(pi / 4 + phi / 2) * ((1 - s) / (1 + s)) ^ (e / 2))
  return A * math.rad(p.lon), A * y
end

local function planLeg(from, to, headwind)
  local dist, course = inverse(from.lat, from.lon, to.lat, to.lon)
  local leg = { from = from.code, to = to.code, km = dist / 1000, course = math.deg(course), chart = 0, north = from.lat }
  local px, py = mercator(from)
  for k = 1, 8 do
    local w = waypoint(from, to, k / 8.5)
    local x, y = mercator(w)
    leg.chart = leg.chart + math.sqrt((x - px) ^ 2 + (y - py) ^ 2) / 1000
    if w.lat > leg.north then leg.north = w.lat end
    px, py = x, y
  end
  local hours = leg.km / (900 - headwind * sin(course))
  leg.fuel = 0
  local mass = 160
  for _ = 1, math.floor(hours) + 1 do
    local burn = mass * 0.034
    leg.fuel, mass = leg.fuel + burn, mass - burn
  end
  return leg
end

local longest, km, fuel, chart, courses = nil, 0, 0, 0, 0
for i, from in ipairs(airports) do
  for j, to in ipairs(airports) do
    if i ~= j then
      local leg = planLeg(from, to, 40 + (i + j) % 7)
      km, fuel, chart = km + leg.km, fuel + leg.fuel, chart + leg.chart
      courses = courses + leg.course
      if not longest or leg.km > longest.km then longest = leg end
    end
  end
end

print(string.format("longest %s-%s %.3f km course %.3f north to %.3f", longest.from, longest.to, longest.km, longest.course, longest.north))
print(string.format("network %.3f km fuel %.3f t iterations %d", km, fuel, iterationsUsed))
print(string.format("checksum %.4f %.4f", chart, courses))
