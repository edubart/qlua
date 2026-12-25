--@ numeric small=1094
-- Predicts when a few low-orbit satellites rise above the horizon of ground
-- stations: Kepler propagation with J2 drift, frame rotation, look angles.

local N = tonumber(arg and arg[1]) or 55000

local MU, RE, J2 = 398600.4418, 6378.137, 1.08262668e-3
local EARTH_RATE = 7.2921159e-5
local TWO_PI = 2 * math.pi
local sin, cos, sqrt, rad, deg = math.sin, math.cos, math.sqrt, math.rad, math.deg

local Satellite = {}
Satellite.__index = Satellite

function Satellite.new(name, altitude, ecc, incl, raan, argp, m0)
  local self = setmetatable({}, Satellite)
  self.name = name
  self.a = RE + altitude
  self.e = ecc
  self.i = rad(incl)
  self.raan0 = rad(raan)
  self.argp0 = rad(argp)
  self.m0 = rad(m0)
  self.n = sqrt(MU / self.a ^ 3)
  local p = self.a * (1 - ecc * ecc)
  local k = 1.5 * J2 * (RE / p) * (RE / p) * self.n
  self.raanDot = -k * cos(self.i)
  self.argpDot = k * (2 - 2.5 * sin(self.i) * sin(self.i))
  return self
end

function Satellite:eccentricAnomaly(m)
  local e = self.e
  local E = m
  for _ = 1, 12 do
    local d = (E - e * sin(E) - m) / (1 - e * cos(E))
    E = E - d
    if math.abs(d) < 1e-11 then break end
  end
  return E
end

-- position in the inertial frame, km
function Satellite:positionAt(t)
  local m = (self.m0 + self.n * t) % TWO_PI
  local E = self:eccentricAnomaly(m)
  local px = self.a * (cos(E) - self.e)
  local py = self.a * sqrt(1 - self.e * self.e) * sin(E)
  local w = self.argp0 + self.argpDot * t
  local o = self.raan0 + self.raanDot * t
  local cw, sw, co, so = cos(w), sin(w), cos(o), sin(o)
  local ci, si = cos(self.i), sin(self.i)
  local ux, uy = cw * px - sw * py, sw * px + cw * py
  return {
    x = co * ux - so * ci * uy,
    y = so * ux + co * ci * uy,
    z = si * uy,
  }
end

local function toEarthFixed(p, t)
  local th = EARTH_RATE * t
  local c, s = cos(th), sin(th)
  return { x = c * p.x + s * p.y, y = -s * p.x + c * p.y, z = p.z }
end

local function newStation(name, lat, lon, mask)
  local la, lo = rad(lat), rad(lon)
  local st = { name = name, mask = rad(mask), passes = {} }
  st.pos = { x = RE * cos(la) * cos(lo), y = RE * cos(la) * sin(lo), z = RE * sin(la) }
  st.up = { x = cos(la) * cos(lo), y = cos(la) * sin(lo), z = sin(la) }
  return st
end

local function sub(a, b) return { x = a.x - b.x, y = a.y - b.y, z = a.z - b.z } end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end

local function elevation(station, satPos)
  local d = sub(satPos, station.pos)
  local range = sqrt(dot(d, d))
  return math.asin(dot(d, station.up) / range), range
end

local function trackPass(state, station, sat, t, el, range)
  if el > station.mask then
    if not state.current then
      state.current = { sat = sat.name, start = t, maxEl = el, minRange = range }
    end
    local p = state.current
    if el > p.maxEl then p.maxEl = el end
    if range < p.minRange then p.minRange = range end
  elseif state.current then
    local p = state.current
    p.stop = t
    station.passes[#station.passes + 1] = p
    state.current = nil
  end
end

local fleet = {
  Satellite.new("AURORA-1", 550, 0.001, 97.6, 10, 90, 0),
  Satellite.new("AURORA-2", 550, 0.001, 97.6, 100, 90, 120),
  Satellite.new("KESTREL", 780, 0.004, 86.4, 45, 30, 200),
  Satellite.new("HERON", 1200, 0.03, 63.4, 210, 270, 15),
}
local stations = {
  newStation("Kiruna", 67.86, 20.22, 5),
  newStation("Santiago", -33.45, -70.67, 10),
  newStation("Perth", -31.95, 115.86, 10),
  newStation("Nairobi", -1.29, 36.82, 8),
}

local step = 30
for _, sat in ipairs(fleet) do
  local states = {}
  for i = 1, #stations do states[i] = {} end
  for k = 0, N - 1 do
    local t = k * step
    local fixed = toEarthFixed(sat:positionAt(t), t)
    for i, st in ipairs(stations) do
      local el, range = elevation(st, fixed)
      trackPass(states[i], st, sat, t, el, range)
    end
  end
end

local check = 0
for _, st in ipairs(stations) do
  local total, best = 0, 0
  for _, p in ipairs(st.passes) do
    total = total + (p.stop - p.start)
    if p.maxEl > best then best = p.maxEl end
    check = check + p.minRange * 0.001 + deg(p.maxEl)
  end
  print(string.format("%-9s passes=%d contact=%.1f min best=%.3f deg",
    st.name, #st.passes, total / 60, deg(best)))
end
print(string.format("checksum %.6f", check))
