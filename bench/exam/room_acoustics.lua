--@ numeric small=1
-- Impulse response of a shoebox room by the image source method, in three octave
-- bands, with reverberation time and clarity read from the decay curve.

local ORDER = tonumber(arg and arg[1]) or 40
local C = 343.0
local RATE = 8000
local LENGTH = 8000

local bands = { 250, 1000, 4000 }
local airLoss = { 0.0003, 0.0011, 0.0070 }

local materials = {
  concrete = { 0.01, 0.02, 0.03 },
  carpet   = { 0.08, 0.37, 0.65 },
  plaster  = { 0.10, 0.04, 0.05 },
  curtain  = { 0.31, 0.75, 0.60 },
  panel    = { 0.22, 0.09, 0.10 },
}

local Vec = {}
Vec.__index = Vec
local function vec(x, y, z) return setmetatable({ x = x, y = y, z = z }, Vec) end
Vec.__add = function(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
Vec.__sub = function(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
function Vec:length() return math.sqrt(self.x ^ 2 + self.y ^ 2 + self.z ^ 2) end

local Room = {}
Room.__index = Room

function Room.new(name, size, walls)
  local self = setmetatable({ name = name, size = size, refl = {} }, Room)
  -- walls are given in the order x0, x1, y0, y1, floor, ceiling
  for i, w in ipairs(walls) do
    local r = {}
    for b = 1, #bands do r[b] = math.sqrt(1 - materials[w][b]) end
    self.refl[i] = r
  end
  self.walls = walls
  return self
end

function Room:volume() return self.size.x * self.size.y * self.size.z end

function Room:sabine(band)
  local s = self.size
  local areas = { s.y * s.z, s.y * s.z, s.x * s.z, s.x * s.z, s.x * s.y, s.x * s.y }
  local absorb = 4 * airLoss[band] * self:volume()
  for i, a in ipairs(areas) do
    absorb = absorb + a * materials[self.walls[i]][band]
  end
  return 0.161 * self:volume() / absorb
end

-- position of an image along one axis, and the hits on the two walls
local function image(n, src, len)
  if n % 2 == 0 then
    return n * len + src, math.abs(n) / 2, math.abs(n) / 2
  end
  local a = math.abs(n)
  if n > 0 then
    return (n + 1) * len - src, (a - 1) / 2, (a + 1) / 2
  end
  return (n + 1) * len - src, (a + 1) / 2, (a - 1) / 2
end

function Room:impulse(source, mic, order)
  local out = {}
  for b = 1, #bands do
    local h = {}
    for i = 1, LENGTH do h[i] = 0 end
    out[b] = h
  end
  local count = 0
  local s, refl = self.size, self.refl
  for nx = -order, order do
    local x, x0, x1 = image(nx, source.x, s.x)
    local restY = order - math.abs(nx)
    for ny = -restY, restY do
      local y, y0, y1 = image(ny, source.y, s.y)
      local restZ = restY - math.abs(ny)
      for nz = -restZ, restZ do
        local z, z0, z1 = image(nz, source.z, s.z)
        local d = (vec(x, y, z) - mic):length()
        local t = d / C * RATE
        local k = math.floor(t)
        if k + 2 <= LENGTH then
          local frac = t - k
          for b = 1, #bands do
            local g = refl[1][b] ^ x0 * refl[2][b] ^ x1 * refl[3][b] ^ y0 *
                      refl[4][b] ^ y1 * refl[5][b] ^ z0 * refl[6][b] ^ z1
            g = g * math.exp(-airLoss[b] * d / 2) / (4 * math.pi * d)
            local h = out[b]
            h[k + 1] = h[k + 1] + g * (1 - frac)
            h[k + 2] = h[k + 2] + g * frac
          end
          count = count + 1
        end
      end
    end
  end
  return out, count
end

-- Schroeder backward integration, in dB
local function decayCurve(h)
  local e, sum = {}, 0
  for i = #h, 1, -1 do
    sum = sum + h[i] * h[i]
    e[i] = sum
  end
  local top = e[1]
  for i = 1, #e do
    e[i] = 10 * math.log(e[i] / top + 1e-12) / math.log(10)
  end
  return e
end

-- least squares line between two levels, extrapolated to 60 dB
local function reverbTime(curve, from, to)
  local n, sx, sy, sxx, sxy = 0, 0, 0, 0, 0
  for i = 1, #curve do
    local v = curve[i]
    if v <= from and v >= to then
      local t = (i - 1) / RATE
      n = n + 1
      sx, sy = sx + t, sy + v
      sxx, sxy = sxx + t * t, sxy + t * v
    end
  end
  local slope = (n * sxy - sx * sy) / (n * sxx - sx * sx)
  return -60 / slope
end

local function clarity(h, ms)
  local first = 1
  while h[first] == 0 do first = first + 1 end
  local split = first + math.floor(ms / 1000 * RATE)
  local early, late = 0, 0
  for i = first, #h do
    if i < split then early = early + h[i] ^ 2 else late = late + h[i] ^ 2 end
  end
  return 10 * math.log(early / late) / math.log(10)
end

local rooms = {
  Room.new("classroom", vec(9.2, 7.1, 3.1), { "plaster", "panel", "concrete", "curtain", "carpet", "plaster" }),
  Room.new("chapel", vec(14.5, 8.3, 7.7), { "concrete", "concrete", "plaster", "plaster", "concrete", "panel" }),
  Room.new("studio", vec(5.3, 4.2, 2.8), { "curtain", "panel", "curtain", "panel", "carpet", "panel" }),
}

local total = 0
for _, room in ipairs(rooms) do
  local s = room.size
  local source = vec(s.x * 0.21, s.y * 0.43, 1.6)
  local seats = { vec(s.x * 0.7, s.y * 0.3, 1.2), source + vec(1.1, 1.3, -0.4) }
  for i, mic in ipairs(seats) do
    local h, images = room:impulse(source, mic, ORDER)
    local parts = {}
    for b = 1, #bands do
      local t = reverbTime(decayCurve(h[b]), -5, -20)
      local c50 = clarity(h[b], 50)
      parts[#parts + 1] = string.format("%.3f/%.2f", t, c50)
      total = total + t * 10 + c50 + room:sabine(b)
    end
    print(string.format("%-10s seat %d  %d images  T/C50 %s", room.name, i, images, table.concat(parts, "  ")))
  end
end
print(string.format("checksum %.6f", total))
