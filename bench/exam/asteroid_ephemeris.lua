--@ numeric small=60
-- Ephemeris of small bodies: Kepler orbits, positions as seen from the Earth,
-- brightness, close pairs on the sky, and nights when a body is worth observing.

local DAYS = tonumber(arg and arg[1]) or 3000
local sin, cos, sqrt, floor = math.sin, math.cos, math.sqrt, math.floor
local TWO_PI = 2 * math.pi
local GAUSS = 0.01720209895
local OBLIQUITY = math.rad(23.43928)

local function atan2(y, x)
  if x > 0 then return math.atan(y / x) end
  if x < 0 then return math.atan(y / x) + (y >= 0 and math.pi or -math.pi) end
  return y > 0 and math.pi / 2 or -math.pi / 2
end

local Body = {}
Body.__index = Body

function Body:new(o)
  setmetatable(o, self)
  o.motion = GAUSS / (o.a * sqrt(o.a))
  local cn, sn = cos(o.node), sin(o.node)
  local cw, sw = cos(o.peri), sin(o.peri)
  local ci, si = cos(o.incl), sin(o.incl)
  -- unit vectors towards perihelion and at right angle to it
  o.P = { cn * cw - sn * sw * ci, sn * cw + cn * sw * ci, sw * si }
  o.Q = { -cn * sw - sn * cw * ci, -sn * sw + cn * cw * ci, cw * si }
  return o
end

function Body:eccentricAnomaly(day)
  local m = (self.m0 + self.motion * day) % TWO_PI
  local e = self.e
  local x = m + e * sin(m)
  for _ = 1, 20 do
    local d = (x - e * sin(x) - m) / (1 - e * cos(x))
    x = x - d
    if math.abs(d) < 1e-11 then break end
  end
  return x
end

function Body:position(day)
  local x = self:eccentricAnomaly(day)
  local u = self.a * (cos(x) - self.e)
  local v = self.a * sqrt(1 - self.e ^ 2) * sin(x)
  local P, Q = self.P, self.Q
  return { x = P[1] * u + Q[1] * v, y = P[2] * u + Q[2] * v, z = P[3] * u + Q[3] * v }
end

local Asteroid = setmetatable({}, { __index = Body })
Asteroid.__index = Asteroid

-- the H, G magnitude system
function Asteroid:magnitude(r, delta, phase)
  local t = math.tan(phase / 2)
  local p1 = math.exp(-3.33 * t ^ 0.63)
  local p2 = math.exp(-1.87 * t ^ 1.22)
  return self.H + 5 * math.log(r * delta) / math.log(10)
    - 2.5 * math.log((1 - self.G) * p1 + self.G * p2) / math.log(10)
end

local Comet = setmetatable({}, { __index = Body })
Comet.__index = Comet

function Comet:magnitude(r, delta)
  return self.H + (5 * math.log(delta) + 2.5 * self.G * math.log(r)) / math.log(10)
end

local earth = Body:new { name = "Earth", a = 1.00000011, e = 0.01671022, incl = 0.00000087,
  node = -0.19653524, peri = 1.99330267, m0 = 6.24005822 }

local function observe(body, day, home)
  local p = body:position(day)
  local dx, dy, dz = p.x - home.x, p.y - home.y, p.z - home.z
  local delta = sqrt(dx * dx + dy * dy + dz * dz)
  -- light time
  p = body:position(day - delta * 0.0057755)
  dx, dy, dz = p.x - home.x, p.y - home.y, p.z - home.z
  delta = sqrt(dx * dx + dy * dy + dz * dz)
  local r = sqrt(p.x ^ 2 + p.y ^ 2 + p.z ^ 2)
  local rEarth = sqrt(home.x ^ 2 + home.y ^ 2 + home.z ^ 2)
  local yq = dy * cos(OBLIQUITY) - dz * sin(OBLIQUITY)
  local zq = dy * sin(OBLIQUITY) + dz * cos(OBLIQUITY)
  local cosPhase = (r * r + delta * delta - rEarth * rEarth) / (2 * r * delta)
  local cosElong = (rEarth * rEarth + delta * delta - r * r) / (2 * rEarth * delta)
  local phase = math.acos(math.max(-1, math.min(1, cosPhase)))
  return {
    body = body,
    ra = atan2(yq, dx) % TWO_PI,
    dec = math.asin(zq / delta),
    dist = delta,
    elongation = math.acos(math.max(-1, math.min(1, cosElong))),
    mag = body:magnitude(r, delta, phase),
  }
end

local function separation(a, b)
  local s1, s2 = sin((a.dec - b.dec) / 2), sin((a.ra - b.ra) / 2)
  return 2 * math.asin(sqrt(s1 * s1 + cos(a.dec) * cos(b.dec) * s2 * s2))
end

local function sexagesimal(ra, dec)
  local h = ra / TWO_PI * 24
  local d = math.abs(math.deg(dec))
  return string.format("%02dh%02dm %s%02d'%02d", floor(h), floor(h * 60) % 60,
    dec < 0 and "-" or "+", floor(d), floor(d * 60) % 60)
end

local seed = 31337
local function uniform(lo, hi)
  seed = (seed * 16807) % 2147483647
  return lo + (hi - lo) * seed / 2147483647
end

local bodies = {}
for i = 1, 60 do
  local kind = i % 6 == 0 and Comet or Asteroid
  local far = kind == Comet
  bodies[i] = kind:new {
    name = string.format("%s-%03d", far and "C" or "A", i),
    a = far and uniform(3, 9) or uniform(2.1, 3.3), e = far and uniform(0.5, 0.85) or uniform(0.01, 0.28),
    incl = uniform(0, far and 1.2 or 0.35), node = uniform(0, TWO_PI), peri = uniform(0, TWO_PI),
    m0 = uniform(0, TWO_PI), H = uniform(6, 13), G = far and 4 or 0.15,
  }
end

local nights, pairsFound, sum = {}, 0, 0
local brightest, closest
for day = 0, DAYS - 1 do
  local home = earth:position(day)
  local sky = {}
  for i, b in ipairs(bodies) do
    local o = observe(b, day, home)
    o.day = day
    if o.elongation > 1.05 then sky[#sky + 1] = o end
    if o.elongation > 2.3 and o.mag < 14 then nights[i] = (nights[i] or 0) + 1 end
    if not brightest or o.mag < brightest.mag then brightest = o end
    sum = sum + o.ra + o.dec + o.dist * 0.1
  end
  if day % 5 == 0 then
    table.sort(sky, function(p, q) return p.dec < q.dec end)
    for i = 1, #sky do
      local j = i + 1
      while sky[j] and sky[j].dec - sky[i].dec < 0.02 do
        local s = separation(sky[i], sky[j])
        if s < 0.02 then
          pairsFound = pairsFound + 1
          if not closest or s < closest.s then closest = { s = s, a = sky[i], b = sky[j] } end
        end
        j = j + 1
      end
    end
  end
end

local good = 0
for i = 1, #bodies do good = good + (nights[i] or 0) end
print(string.format("brightest %s mag %.2f on day %d at %s", brightest.body.name, brightest.mag, brightest.day,
  sexagesimal(brightest.ra, brightest.dec)))
if closest then
  print(string.format("%d close pairs, best %s and %s, %.3f arcmin", pairsFound, closest.a.body.name,
    closest.b.body.name, math.deg(closest.s) * 60))
end
print(string.format("%d good nights, checksum %.6f", good, sum))
