--@ numeric small=5
-- A school of fish with the three steering rules of Reynolds (keep apart, swim
-- the same way, stay together).  Neighbours come from a hash grid that is built
-- again in each frame.
-- Check: at the end the grid must find the same neighbour pairs as the plain
-- test of all pairs (pairs = grid), and the fish must swim more in the same
-- direction than at the start (order goes from near 0 towards 1).
local N = tonumber(arg and arg[1]) or 470

local COUNT = 200
local SIZE = 100
local SIGHT = 8
local MAX_SPEED, MAX_FORCE = 1.2, 0.05

local Random = {}
Random.__index = Random
function Random.new(seed) return setmetatable({ state = seed }, Random) end
function Random:next()
  self.state = (self.state * 16807 + 11) % 2147483647
  return self.state / 2147483647
end
function Random:range(a, b) return a + (b - a) * self:next() end

local Grid = {}
Grid.__index = Grid

function Grid.new(cellSize)
  return setmetatable({ cellSize = cellSize, cells = {} }, Grid)
end

function Grid:key(x, y)
  return math.floor(x / self.cellSize) * 4096 + math.floor(y / self.cellSize)
end

function Grid:insert(item)
  local key = self:key(item.x, item.y)
  local cell = self.cells[key]
  if not cell then
    cell = {}
    self.cells[key] = cell
  end
  cell[#cell + 1] = item
end

-- all items nearer than the size of a cell, without the item itself
function Grid:near(item)
  local found = {}
  local r = self.cellSize
  for i = -1, 1 do
    for j = -1, 1 do
      local cell = self.cells[self:key(item.x + i * r, item.y + j * r)]
      if cell then
        for _, other in ipairs(cell) do
          local dx, dy = other.x - item.x, other.y - item.y
          if other ~= item and dx * dx + dy * dy < r * r then
            found[#found + 1] = other
          end
        end
      end
    end
  end
  return found
end

local function limit(x, y, most)
  local len = math.sqrt(x * x + y * y)
  if len > most then
    return x / len * most, y / len * most
  end
  return x, y
end

local Fish = {}
Fish.__index = Fish

function Fish.new(random)
  return setmetatable({
    x = random:range(20, SIZE - 20), y = random:range(20, SIZE - 20),
    vx = random:range(-1, 1), vy = random:range(-1, 1),
    ax = 0, ay = 0,
  }, Fish)
end

-- steer towards a wished velocity
function Fish:steer(wx, wy, weight)
  local len = math.sqrt(wx * wx + wy * wy)
  if len > 0 then
    local fx, fy = limit(wx / len * MAX_SPEED - self.vx, wy / len * MAX_SPEED - self.vy, MAX_FORCE)
    self.ax = self.ax + fx * weight
    self.ay = self.ay + fy * weight
  end
end

function Fish:think(neighbours)
  self.ax, self.ay = 0, 0
  local n = #neighbours
  if n > 0 then
    local sepx, sepy, velx, vely, midx, midy = 0, 0, 0, 0, 0, 0
    for _, other in ipairs(neighbours) do
      local dx, dy = self.x - other.x, self.y - other.y
      local d2 = dx * dx + dy * dy
      if d2 > 0 and d2 < 9 then
        sepx, sepy = sepx + dx / d2, sepy + dy / d2
      end
      velx, vely = velx + other.vx, vely + other.vy
      midx, midy = midx + other.x, midy + other.y
    end
    self:steer(sepx, sepy, 1.6)
    self:steer(velx, vely, 1.0)
    self:steer(midx / n - self.x, midy / n - self.y, 0.8)
  end
  -- turn back at the glass
  if self.x < 10 then self.ax = self.ax + 0.1 elseif self.x > SIZE - 10 then self.ax = self.ax - 0.1 end
  if self.y < 10 then self.ay = self.ay + 0.1 elseif self.y > SIZE - 10 then self.ay = self.ay - 0.1 end
end

function Fish:move()
  self.vx, self.vy = limit(self.vx + self.ax, self.vy + self.ay, MAX_SPEED)
  self.x = self.x + self.vx
  self.y = self.y + self.vy
end

-- 1 when all swim the same way, near 0 when all swim differently
local function order(school)
  local sx, sy = 0, 0
  for _, f in ipairs(school) do
    local speed = math.sqrt(f.vx * f.vx + f.vy * f.vy)
    sx, sy = sx + f.vx / speed, sy + f.vy / speed
  end
  return math.sqrt(sx * sx + sy * sy) / #school
end

local random = Random.new(5)
local school = {}
for i = 1, COUNT do school[i] = Fish.new(random) end
local before = order(school)

local function buildGrid()
  local grid = Grid.new(SIGHT)
  for _, f in ipairs(school) do grid:insert(f) end
  return grid
end

for _ = 1, N do
  local grid = buildGrid()
  for _, f in ipairs(school) do f:think(grid:near(f)) end
  for _, f in ipairs(school) do f:move() end
end

local grid, fromGrid, all = buildGrid(), 0, 0
for i, f in ipairs(school) do
  fromGrid = fromGrid + #grid:near(f)
  for j = i + 1, #school do
    local dx, dy = school[j].x - f.x, school[j].y - f.y
    if dx * dx + dy * dy < SIGHT * SIGHT then all = all + 1 end
  end
end
local mx, my = 0, 0
for _, f in ipairs(school) do mx, my = mx + f.x / COUNT, my + f.y / COUNT end
print(string.format("fish_school pairs=%d grid=%d order=%.4f->%.4f middle=%.6f,%.6f",
  all, fromGrid / 2, before, order(school), mx, my))
