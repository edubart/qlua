--@ other small=10
-- Entity-component style game simulation: a few hundred entities of
-- several kinds, each updated by a per-kind function picked from a dispatch
-- table, collisions resolved through a coarse uniform grid, entities
-- spawned and removed every tick.

local N = tonumber(arg and arg[1]) or 2100  -- number of ticks

local floor, sqrt, format = math.floor, math.sqrt, string.format

local WIDTH, HEIGHT = 1200, 900
local CELL = 60
local GRID_W = floor(WIDTH / CELL)
local GRID_H = floor(HEIGHT / CELL)

local seed = 12345
local function rand()
  seed = (seed * 16807) % 2147483647
  return seed
end
local function randf(lo, hi)
  return lo + (hi - lo) * (rand() / 2147483647)
end

---------------------------------------------------------------- world

local world = {
  entities = {},
  spawned = {},
  next_id = 1,
  tick = 0,
  stats = { spawned = 0, died = 0, hits = 0, shots = 0, pickups = 0 },
  player = nil,
}

local templates = {
  player  = { hp = 500, radius = 10, speed = 3.0 },
  grunt   = { hp = 30,  radius = 8,  speed = 1.5 },
  chaser  = { hp = 20,  radius = 6,  speed = 2.2 },
  turret  = { hp = 80,  radius = 12, speed = 0 },
  bullet  = { hp = 1,   radius = 2,  speed = 6.0 },
  pickup  = { hp = 1,   radius = 5,  speed = 0 },
}

local function spawn(kind, x, y, vx, vy, owner)
  local t = templates[kind]
  local e = {
    id = world.next_id,
    kind = kind,
    x = x, y = y,
    vx = vx or 0, vy = vy or 0,
    hp = t.hp,
    radius = t.radius,
    speed = t.speed,
    owner = owner,
    age = 0,
    cooldown = 0,
    alive = true,
  }
  world.next_id = world.next_id + 1
  world.spawned[#world.spawned + 1] = e
  world.stats.spawned = world.stats.spawned + 1
  return e
end

local function clamp(v, lo, hi)
  if v < lo then return lo elseif v > hi then return hi end
  return v
end

local function steer_towards(e, tx, ty)
  local dx, dy = tx - e.x, ty - e.y
  local d = sqrt(dx * dx + dy * dy)
  if d > 0.001 then
    e.vx = dx / d * e.speed
    e.vy = dy / d * e.speed
  end
  return d
end

local function move(e)
  e.x = e.x + e.vx
  e.y = e.y + e.vy
  if e.x < 0 or e.x >= WIDTH then
    e.vx = -e.vx
    e.x = clamp(e.x, 0, WIDTH - 0.001)
  end
  if e.y < 0 or e.y >= HEIGHT then
    e.vy = -e.vy
    e.y = clamp(e.y, 0, HEIGHT - 0.001)
  end
end

---------------------------------------------------------------- behaviours

local update = {}

function update.player(e, w)
  -- wander between waypoints and shoot at the nearest enemy now and then
  if e.age % 120 == 0 then
    e.tx, e.ty = randf(100, WIDTH - 100), randf(100, HEIGHT - 100)
  end
  steer_towards(e, e.tx, e.ty)
  move(e)
  e.cooldown = e.cooldown - 1
  if e.cooldown <= 0 and e.target and e.target.alive then
    local t = e.target
    local dx, dy = t.x - e.x, t.y - e.y
    local d = sqrt(dx * dx + dy * dy)
    if d > 0 then
      spawn("bullet", e.x, e.y, dx / d * 6, dy / d * 6, e)
      w.stats.shots = w.stats.shots + 1
    end
    e.cooldown = 4
  end
end

function update.grunt(e, w)
  if e.age % 30 == 0 then
    local a = rand() % 8
    local dirs = { {1, 0}, {1, 1}, {0, 1}, {-1, 1}, {-1, 0}, {-1, -1}, {0, -1}, {1, -1} }
    local d = dirs[a + 1]
    e.vx, e.vy = d[1] * e.speed, d[2] * e.speed
  end
  move(e)
end

function update.chaser(e, w)
  local p = w.player
  if p and p.alive then
    steer_towards(e, p.x, p.y)
  end
  move(e)
end

function update.turret(e, w)
  e.cooldown = e.cooldown - 1
  local p = w.player
  if e.cooldown <= 0 and p and p.alive then
    local dx, dy = p.x - e.x, p.y - e.y
    local d = sqrt(dx * dx + dy * dy)
    if d < 400 and d > 0 then
      spawn("bullet", e.x, e.y, dx / d * 4, dy / d * 4, e)
      w.stats.shots = w.stats.shots + 1
      e.cooldown = 25
    end
  end
end

function update.bullet(e, w)
  e.x = e.x + e.vx
  e.y = e.y + e.vy
  if e.x < 0 or e.x >= WIDTH or e.y < 0 or e.y >= HEIGHT or e.age > 90 then
    e.alive = false
  end
end

function update.pickup(e, w)
  if e.age > 400 then e.alive = false end
end

---------------------------------------------------------------- collisions

local function cell_index(x, y)
  local cx = clamp(floor(x / CELL), 0, GRID_W - 1)
  local cy = clamp(floor(y / CELL), 0, GRID_H - 1)
  return cy * GRID_W + cx + 1
end

local function build_grid(entities)
  local grid = {}
  for i = 1, #entities do
    local e = entities[i]
    local c = cell_index(e.x, e.y)
    local bucket = grid[c]
    if not bucket then
      bucket = {}
      grid[c] = bucket
    end
    bucket[#bucket + 1] = e
  end
  return grid
end

local hostile = {
  player = { grunt = true, chaser = true, turret = true },
  grunt = { player = true },
  chaser = { player = true },
  turret = { player = true },
}

local function on_hit(a, b, w)
  -- returns true if the pair produced an interaction
  if a.kind == "bullet" then
    if b.kind ~= "bullet" and b.kind ~= "pickup" and a.owner ~= b
       and (a.owner == nil or a.owner.kind ~= b.kind) then
      a.alive = false
      b.hp = b.hp - 10
      w.stats.hits = w.stats.hits + 1
      return true
    end
    return false
  elseif a.kind == "pickup" then
    if b.kind == "player" then
      a.alive = false
      b.hp = b.hp + 15
      w.stats.pickups = w.stats.pickups + 1
      return true
    end
    return false
  end
  local h = hostile[a.kind]
  if h and h[b.kind] then
    a.hp = a.hp - 1
    b.hp = b.hp - 1
    return true
  end
  return false
end

local function collide(grid, entities, w)
  local contacts = 0
  for i = 1, #entities do
    local a = entities[i]
    if a.alive then
      local cx = clamp(floor(a.x / CELL), 0, GRID_W - 1)
      local cy = clamp(floor(a.y / CELL), 0, GRID_H - 1)
      for gy = cy - 1, cy + 1 do
        if gy >= 0 and gy < GRID_H then
          for gx = cx - 1, cx + 1 do
            if gx >= 0 and gx < GRID_W then
              local bucket = grid[gy * GRID_W + gx + 1]
              if bucket then
                for j = 1, #bucket do
                  local b = bucket[j]
                  if b ~= a and b.alive and a.id < b.id then
                    local dx, dy = a.x - b.x, a.y - b.y
                    local r = a.radius + b.radius
                    if dx * dx + dy * dy < r * r then
                      if on_hit(a, b, w) or on_hit(b, a, w) then
                        contacts = contacts + 1
                      end
                    end
                  end
                end
              end
            end
          end
        end
      end
    end
  end
  return contacts
end

---------------------------------------------------------------- game loop

local function nearest_enemy(p, entities)
  local best, bestd = nil, math.huge
  for i = 1, #entities do
    local e = entities[i]
    if e.alive and hostile.player[e.kind] then
      local dx, dy = e.x - p.x, e.y - p.y
      local d = dx * dx + dy * dy
      if d < bestd then best, bestd = e, d end
    end
  end
  return best
end

local function flush_spawns(w)
  local list = w.entities
  for i = 1, #w.spawned do
    list[#list + 1] = w.spawned[i]
    w.spawned[i] = nil
  end
end

local function remove_dead(w)
  local list, n = w.entities, 0
  for i = 1, #list do
    local e = list[i]
    if e.alive and e.hp > 0 then
      n = n + 1
      list[n] = e
    else
      if e.alive then w.stats.died = w.stats.died + 1 end
      if e.kind == "grunt" and rand() % 3 == 0 then
        spawn("pickup", e.x, e.y)
      end
      e.alive = false
    end
  end
  for i = #list, n + 1, -1 do list[i] = nil end
end

local spawn_kinds = { "grunt", "grunt", "grunt", "chaser", "chaser", "turret" }

local function populate(w, count)
  for _ = 1, count do
    local kind = spawn_kinds[rand() % #spawn_kinds + 1]
    local e = spawn(kind, randf(0, WIDTH), randf(0, HEIGHT))
    if kind == "grunt" then
      e.vx, e.vy = randf(-1.5, 1.5), randf(-1.5, 1.5)
    end
  end
end

world.player = spawn("player", WIDTH / 2, HEIGHT / 2)
populate(world, 300)
flush_spawns(world)

local total_contacts = 0
for tick = 1, N do
  world.tick = tick
  local entities = world.entities
  local p = world.player
  if p.alive and tick % 5 == 1 then
    p.target = nearest_enemy(p, entities)
  end
  for i = 1, #entities do
    local e = entities[i]
    if e.alive then
      update[e.kind](e, world)
      e.age = e.age + 1
    end
  end
  local grid = build_grid(entities)
  total_contacts = total_contacts + collide(grid, entities, world)
  remove_dead(world)
  if not p.alive then
    -- respawn the player so the simulation keeps its shape
    world.player = spawn("player", WIDTH / 2, HEIGHT / 2)
  end
  local count = #world.entities
  if count < 280 then populate(world, 20) end
  flush_spawns(world)
end

-- checksum over the final state
local kinds = {}
local hpsum, possum = 0, 0
for i = 1, #world.entities do
  local e = world.entities[i]
  kinds[e.kind] = (kinds[e.kind] or 0) + 1
  hpsum = hpsum + e.hp
  possum = possum + floor(e.x) * 3 + floor(e.y)
end
local s = world.stats
assert(s.spawned - #world.entities >= s.died, "bookkeeping mismatch")
print(format("gamelogic ticks=%d alive=%d grunt=%d chaser=%d turret=%d bullet=%d spawned=%d died=%d hits=%d shots=%d pickups=%d contacts=%d hp=%d pos=%d",
  N, #world.entities, kinds.grunt or 0, kinds.chaser or 0, kinds.turret or 0,
  kinds.bullet or 0, s.spawned, s.died, s.hits, s.shots, s.pickups,
  total_contacts, hpsum, possum))
