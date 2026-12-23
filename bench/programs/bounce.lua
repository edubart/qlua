--@ other small=50
-- Balls bouncing in a box: each ball is an object with a float position and
-- velocity, moved by a method that applies gravity and friction and reflects
-- the ball off the walls; counts bounces and reports the final state.
-- Stresses: method calls, float field arithmetic, branches.

local N = tonumber(arg and arg[1]) or 7500

local WIDTH, HEIGHT = 500.0, 400.0
local GRAVITY, FRICTION, DT = 9.81, 0.9999, 0.05

local Ball = {}
Ball.__index = Ball

function Ball.new(x, y, vx, vy, radius)
  return setmetatable({ x = x, y = y, vx = vx, vy = vy, radius = radius }, Ball)
end

-- Advances the ball by one time step; returns true if it hit a wall.
function Ball:step()
  local r = self.radius
  self.vy = self.vy + GRAVITY * DT
  self.vx = self.vx * FRICTION
  self.vy = self.vy * FRICTION
  self.x = self.x + self.vx * DT
  self.y = self.y + self.vy * DT

  local bounced = false
  if self.x - r < 0 then
    self.x = r
    self.vx = -self.vx
    bounced = true
  elseif self.x + r > WIDTH then
    self.x = WIDTH - r
    self.vx = -self.vx
    bounced = true
  end
  if self.y - r < 0 then
    self.y = r
    self.vy = -self.vy
    bounced = true
  elseif self.y + r > HEIGHT then
    self.y = HEIGHT - r
    -- lose some energy on the floor
    self.vy = -self.vy * 0.99
    bounced = true
  end
  return bounced
end

function Ball:energy()
  return 0.5 * (self.vx * self.vx + self.vy * self.vy) + GRAVITY * (HEIGHT - self.y)
end

local seed = 74755
local function random_float(lo, hi)
  seed = (seed * 16807) % 2147483647
  return lo + (hi - lo) * (seed / 2147483647)
end

local function simulate(nballs, steps)
  local balls = {}
  for i = 1, nballs do
    local radius = random_float(2, 10)
    balls[i] = Ball.new(random_float(radius, WIDTH - radius),
                        random_float(radius, HEIGHT - radius),
                        random_float(-300, 300), random_float(-300, 300),
                        radius)
  end
  local bounces = 0
  for _ = 1, steps do
    for i = 1, nballs do
      if balls[i]:step() then
        bounces = bounces + 1
      end
    end
  end
  local energy, xsum = 0.0, 0.0
  for i = 1, nballs do
    local b = balls[i]
    if b.x < b.radius or b.x > WIDTH - b.radius or b.y < b.radius or b.y > HEIGHT - b.radius then
      error("ball escaped the box")
    end
    energy = energy + b:energy()
    xsum = xsum + b.x
  end
  return bounces, energy, xsum
end

local bounces, energy, xsum = simulate(100, N)
local total_bounces = bounces
for _ = 1, 9 do
  local b = simulate(100, N)
  total_bounces = total_bounces + b
end
print(string.format("bounce %d %.4f %.4f", total_bounces, energy, xsum))
