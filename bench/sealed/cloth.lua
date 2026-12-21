-- A hanging cloth in the wind: Verlet integration of particles joined by
-- distance constraints, colliding with a ball.  Uses a small vector class.

local Vec = {}
Vec.__index = Vec

local function vec(x, y, z) return setmetatable({ x = x, y = y, z = z }, Vec) end

function Vec.__add(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
function Vec.__sub(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
function Vec.__mul(a, s) return vec(a.x * s, a.y * s, a.z * s) end
function Vec:dot(b) return self.x * b.x + self.y * b.y + self.z * b.z end
function Vec:length() return math.sqrt(self:dot(self)) end
function Vec:copy() return vec(self.x, self.y, self.z) end

function Vec:cross(b)
  return vec(self.y * b.z - self.z * b.y, self.z * b.x - self.x * b.z, self.x * b.y - self.y * b.x)
end

function Vec:normalized()
  local length = self:length()
  if length == 0 then return vec(0, 0, 0) end
  return self * (1 / length)
end

-- In place, for the places where a new vector per call would be wasteful
function Vec:addScaled(b, s)
  self.x = self.x + b.x * s
  self.y = self.y + b.y * s
  self.z = self.z + b.z * s
end

----------------------------------------------------------------- particles
local Particle = {}
Particle.__index = Particle

function Particle.new(pos, mass)
  return setmetatable({ pos = pos, old = pos:copy(), force = vec(0, 0, 0), mass = mass, pinned = false }, Particle)
end

function Particle:integrate(dt, damping)
  if not self.pinned then
    local velocity = (self.pos - self.old) * damping
    local nextPos = self.pos + velocity + self.force * (dt * dt / self.mass)
    self.old, self.pos = self.pos, nextPos
  end
  self.force = vec(0, 0, 0)
end

--------------------------------------------------------------------- cloth
local Cloth = {}
Cloth.__index = Cloth

function Cloth.new(columns, rows, spacing)
  local cloth = setmetatable({ columns = columns, rows = rows, particles = {}, links = {} }, Cloth)
  for row = 1, rows do
    for column = 1, columns do
      local pos = vec((column - 1) * spacing, 0, (row - 1) * spacing)
      cloth.particles[#cloth.particles + 1] = Particle.new(pos, 0.1)
    end
  end
  for row = 1, rows do
    for column = 1, columns do
      if column < columns then cloth:link(column, row, column + 1, row) end
      if row < rows then cloth:link(column, row, column, row + 1) end
      if column < columns and row < rows then
        cloth:link(column, row, column + 1, row + 1)
        cloth:link(column + 1, row, column, row + 1)
      end
    end
  end
  return cloth
end

function Cloth:at(column, row) return self.particles[(row - 1) * self.columns + column] end

function Cloth:link(c1, r1, c2, r2)
  local a, b = self:at(c1, r1), self:at(c2, r2)
  self.links[#self.links + 1] = { a = a, b = b, rest = (a.pos - b.pos):length() }
end

-- The wind pushes each triangle along its normal
function Cloth:applyWind(wind)
  local function push(p, q, r)
    local normal = (q.pos - p.pos):cross(r.pos - p.pos)
    local force = normal * (normal:normalized():dot(wind) / 3)
    p.force = p.force + force
    q.force = q.force + force
    r.force = r.force + force
  end
  for row = 1, self.rows - 1 do
    for column = 1, self.columns - 1 do
      local a, b = self:at(column, row), self:at(column + 1, row)
      local c, d = self:at(column, row + 1), self:at(column + 1, row + 1)
      push(a, b, c)
      push(d, c, b)
    end
  end
end

function Cloth:satisfyLinks(iterations)
  for _ = 1, iterations do
    for _, link in ipairs(self.links) do
      local a, b = link.a, link.b
      local delta = b.pos - a.pos
      local length = delta:length()
      local correction = (length - link.rest) / length
      if a.pinned then
        if not b.pinned then b.pos:addScaled(delta, -correction) end
      elseif b.pinned then
        a.pos:addScaled(delta, correction)
      else
        a.pos:addScaled(delta, correction * 0.5)
        b.pos:addScaled(delta, -correction * 0.5)
      end
    end
  end
end

function Cloth:collide(ball)
  local touching = 0
  for _, p in ipairs(self.particles) do
    local offset = p.pos - ball.center
    local distance = offset:length()
    if distance < ball.radius and not p.pinned then
      p.pos = ball.center + offset:normalized() * ball.radius
      touching = touching + 1
    end
  end
  return touching
end

function Cloth:step(dt, wind, ball)
  local gravity = vec(0, -9.81, 0)
  self:applyWind(wind)
  for _, p in ipairs(self.particles) do
    p.force:addScaled(gravity, p.mass)
    p:integrate(dt, 0.99)
  end
  self:satisfyLinks(4)
  return self:collide(ball)
end

local N = tonumber(arg and arg[1]) or 150
local cloth = Cloth.new(16, 12, 0.25)
for column = 1, cloth.columns, 5 do cloth:at(column, 1).pinned = true end
local ball = { center = vec(1.9, -1.8, 0.6), radius = 0.7 }
local contacts = 0
for i = 1, N do
  local t = i / 60
  local wind = vec(math.sin(t * 1.3), 0, 4 * math.cos(t * 0.7)) * 0.8
  contacts = contacts + cloth:step(1 / 60, wind, ball)
end
local center, stretch = vec(0, 0, 0), 0
for _, p in ipairs(cloth.particles) do center = center + p.pos * (1 / #cloth.particles) end
for _, link in ipairs(cloth.links) do
  stretch = math.max(stretch, (link.a.pos - link.b.pos):length() / link.rest)
end
print(string.format("cloth links=%d center=%.5f,%.5f,%.5f stretch=%.5f contacts=%d",
  #cloth.links, center.x, center.y, center.z, stretch, contacts))
