-- Entity-component world as in a small game: entities are sets of components,
-- systems iterate over the entities that match them, and events are queued.

local World = {}
World.__index = World

function World.new(width, height)
  return setmetatable({
    width = width, height = height, tick = 0, nextId = 1, alive = 0,
    entities = {}, systems = {}, listeners = {}, queue = {},
  }, World)
end

function World:spawn(components)
  components.id = self.nextId
  self.nextId = self.nextId + 1
  self.alive = self.alive + 1
  self.entities[#self.entities + 1] = components
  for _, system in ipairs(self.systems) do system:consider(components) end
  return components
end

function World:addSystem(needs, update)
  local system = { needs = needs, update = update, members = {} }
  function system:consider(entity)
    for _, name in ipairs(self.needs) do
      if entity[name] == nil then return end
    end
    self.members[#self.members + 1] = entity
  end
  self.systems[#self.systems + 1] = system
end

function World:on(event, handler)
  local list = self.listeners[event] or {}
  self.listeners[event] = list
  list[#list + 1] = handler
end

function World:emit(event, ...) self.queue[#self.queue + 1] = { event, ... } end

local function removeDead(list)
  local kept = 0
  for i = 1, #list do
    local entity = list[i]
    list[i] = nil
    if not entity.dead then
      kept = kept + 1
      list[kept] = entity
    end
  end
end

function World:step(dt)
  self.tick = self.tick + 1
  for _, system in ipairs(self.systems) do
    system.update(self, system.members, dt)
  end
  local queue = self.queue
  self.queue = {}
  for _, event in ipairs(queue) do
    for _, handler in ipairs(self.listeners[event[1]] or {}) do handler(self, event[2], event[3]) end
  end
  removeDead(self.entities)
  for _, system in ipairs(self.systems) do removeDead(system.members) end
end

----------------------------------------------------------------- systems
local seed = 4321
local function random(low, high)
  seed = seed * 16807 % 2147483647
  return low + seed % (high - low + 1)
end

local function movement(world, members, dt)
  for _, e in ipairs(members) do
    local pos, vel = e.position, e.velocity
    pos.x, pos.y = pos.x + vel.x * dt, pos.y + vel.y * dt
    if pos.x < 0 or pos.x > world.width then vel.x = -vel.x end
    if pos.y < 0 or pos.y > world.height then vel.y = -vel.y end
  end
end

local function steering(_, members)
  for _, e in ipairs(members) do
    local target = e.hunter.target
    if target and not target.dead then
      local dx, dy = target.position.x - e.position.x, target.position.y - e.position.y
      local d = math.sqrt(dx * dx + dy * dy) + 0.001
      e.velocity.x, e.velocity.y = dx / d * e.hunter.speed, dy / d * e.hunter.speed
    end
  end
end

-- Uniform grid: hunters look for prey in their own and neighbouring cells
local CELL = 50
local function hunting(world, members)
  local grid, floor = {}, math.floor
  for _, e in ipairs(members) do
    if e.prey then
      local key = floor(e.position.x / CELL) * 1000 + floor(e.position.y / CELL)
      local cell = grid[key]
      if cell then cell[#cell + 1] = e else grid[key] = { e } end
    end
  end
  for _, e in ipairs(members) do
    if e.hunter then
      local cx, cy = floor(e.position.x / CELL), floor(e.position.y / CELL)
      local best, bestDistance = nil, CELL * CELL
      for gx = cx - 1, cx + 1 do
        for gy = cy - 1, cy + 1 do
          for _, prey in ipairs(grid[gx * 1000 + gy] or {}) do
            local dx, dy = prey.position.x - e.position.x, prey.position.y - e.position.y
            local d = dx * dx + dy * dy
            if d < bestDistance then best, bestDistance = prey, d end
          end
        end
      end
      e.hunter.target = best
      if best and bestDistance < 36 then world:emit("hit", e, best) end
    end
  end
end

local function aging(world, members)
  for _, e in ipairs(members) do
    e.lifetime = e.lifetime - 1
    if e.lifetime <= 0 then world:emit("death", e) end
  end
end

local function newPrey(world)
  world:spawn {
    position = { x = random(0, 800), y = random(0, 600) },
    velocity = { x = random(-20, 20), y = random(-20, 20) },
    health = 30, prey = true, lifetime = random(100, 400),
  }
end

local world = World.new(800, 600)
world:addSystem({ "hunter", "position", "velocity" }, steering)
world:addSystem({ "position", "velocity" }, movement)
world:addSystem({ "position" }, hunting)
world:addSystem({ "lifetime" }, aging)

local deaths, score = 0, 0
world:on("hit", function(w, hunter, prey)
  prey.health = prey.health - hunter.hunter.damage
  score = score + hunter.hunter.damage
  if prey.health <= 0 then w:emit("death", prey) end
end)
world:on("death", function(w, entity)
  if entity.dead then return end
  entity.dead = true
  deaths = deaths + 1
  w.alive = w.alive - 1
  newPrey(w)
end)

local N = tonumber(arg and arg[1]) or 1700
for _ = 1, 250 do newPrey(world) end
for i = 1, 40 do
  world:spawn {
    position = { x = random(0, 800), y = random(0, 600) }, velocity = { x = 0, y = 0 },
    hunter = { speed = 30 + i % 10, damage = 5 + i % 4 },
  }
end
for _ = 1, N do world:step(0.1) end
local sum = 0
for _, e in ipairs(world.entities) do sum = sum + e.id * 3 + math.floor(e.position.x) + math.floor(e.position.y) end
print(string.format("entities ticks=%d alive=%d deaths=%d score=%d sum=%d", world.tick, world.alive, deaths, score, sum))
