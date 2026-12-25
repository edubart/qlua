--@ numeric small=1
-- A pool table simulated with vector objects: ball collisions, cushions,
-- rolling friction and pockets, over a series of break shots.

local shots = tonumber(arg and arg[1]) or 3

local Vec = {}
Vec.__index = Vec
local function V(x, y) return setmetatable({ x = x, y = y }, Vec) end
Vec.__add = function(a, b) return V(a.x + b.x, a.y + b.y) end
Vec.__sub = function(a, b) return V(a.x - b.x, a.y - b.y) end
Vec.__mul = function(a, k) return V(a.x * k, a.y * k) end
Vec.__unm = function(a) return V(-a.x, -a.y) end
function Vec:dot(o) return self.x * o.x + self.y * o.y end
function Vec:length() return math.sqrt(self:dot(self)) end

local WIDTH, HEIGHT, RADIUS, POCKET = 2.54, 1.27, 0.0286, 0.065
local FRICTION, CUSHION, RESTITUTION = 0.35, 0.78, 0.96

local Ball = {}
Ball.__index = Ball
function Ball.new(id, pos)
  return setmetatable({ id = id, pos = pos, vel = V(0, 0), alive = true }, Ball)
end

function Ball:advance(dt)
  local speed = self.vel:length()
  if speed == 0 then return end
  self.pos = self.pos + self.vel * dt
  local slower = speed - FRICTION * dt
  if slower <= 0 then
    self.vel = V(0, 0)
  else
    self.vel = self.vel * (slower / speed)
  end
end

function Ball:bounce()
  local p, v, hits = self.pos, self.vel, 0
  if p.x < RADIUS and v.x < 0 or p.x > WIDTH - RADIUS and v.x > 0 then
    v = V(-v.x * CUSHION, v.y)
    hits = hits + 1
  end
  if p.y < RADIUS and v.y < 0 or p.y > HEIGHT - RADIUS and v.y > 0 then
    v = V(v.x, -v.y * CUSHION)
    hits = hits + 1
  end
  self.vel = v
  return hits
end

local Table = {}
Table.__index = Table

function Table.new()
  local t = setmetatable({ balls = {}, potted = {}, collisions = 0, cushions = 0, time = 0 }, Table)
  t.pockets = {
    V(0, 0), V(WIDTH / 2, 0), V(WIDTH, 0),
    V(0, HEIGHT), V(WIDTH / 2, HEIGHT), V(WIDTH, HEIGHT),
  }
  t.balls[1] = Ball.new(0, V(WIDTH * 0.25, HEIGHT / 2))
  local id = 0
  for row = 0, 4 do
    for k = 0, row do
      id = id + 1
      local x = WIDTH * 0.72 + row * RADIUS * 1.76
      local y = HEIGHT / 2 + (k - row / 2) * RADIUS * 2.04
      t.balls[#t.balls + 1] = Ball.new(id, V(x, y))
    end
  end
  return t
end

function Table:collide(a, b)
  local gap = b.pos - a.pos
  local d2 = gap:dot(gap)
  if d2 >= 4 * RADIUS * RADIUS or d2 == 0 then return end
  local d = math.sqrt(d2)
  local normal = gap * (1 / d)
  local approach = (a.vel - b.vel):dot(normal)
  if approach <= 0 then return end
  local impulse = normal * (approach * (1 + RESTITUTION) / 2)
  a.vel = a.vel - impulse
  b.vel = b.vel + impulse
  local push = normal * ((2 * RADIUS - d) / 2)
  a.pos, b.pos = a.pos - push, b.pos + push
  self.collisions = self.collisions + 1
end

function Table:pot(ball)
  for _, pocket in ipairs(self.pockets) do
    if (ball.pos - pocket):length() < POCKET then
      ball.alive = false
      self.potted[#self.potted + 1] = ball.id
      return true
    end
  end
  return false
end

function Table:step(dt)
  local balls = self.balls
  for i = #balls, 1, -1 do
    local ball = balls[i]
    ball:advance(dt)
    self.cushions = self.cushions + ball:bounce()
    if self:pot(ball) then table.remove(balls, i) end
  end
  for i = 1, #balls - 1 do
    for j = i + 1, #balls do self:collide(balls[i], balls[j]) end
  end
  self.time = self.time + dt
end

function Table:energy()
  local e = 0
  for _, b in ipairs(self.balls) do e = e + b.vel:dot(b.vel) / 2 end
  return e
end

function Table:shoot(angle, speed)
  self.balls[1].vel = V(math.cos(angle), math.sin(angle)) * speed
  local steps = 0
  repeat
    self:step(0.002)
    steps = steps + 1
  until steps >= 2500 or (steps % 50 == 0 and self:energy() < 1e-9)
end

local scatter, collisions, cushions, seconds, potted = 0, 0, 0, 0, 0
for s = 1, shots do
  local t = Table.new()
  t:shoot((s - 3) * 0.004, 6 + s % 4)
  for _, ball in ipairs(t.balls) do
    scatter = scatter + (ball.pos - V(WIDTH / 2, HEIGHT / 2)):length()
  end
  collisions = collisions + t.collisions
  cushions = cushions + t.cushions
  seconds = seconds + t.time
  potted = potted + #t.potted
end
print(string.format("shots %d: %d collisions, %d cushions, %d potted", shots, collisions, cushions, potted))
print(string.format("rolling time %.3f s, scatter %.6f", seconds, scatter))
