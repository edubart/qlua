--@ other small=1
-- A turn-based dungeon crawler that plays itself: generates levels of rooms and corridors,
-- spawns monsters with simple AI (sleep, chase, flee), and lets a hero fight down to the stairs.
-- N is the number of dungeon levels.
local n = tonumber(arg and arg[1]) or 45

local WIDTH, HEIGHT = 40, 24
local WALL, FLOOR, STAIRS = "#", ".", ">"

local Random = {}
Random.__index = Random
function Random.new(seed) return setmetatable({ s = seed }, Random) end
function Random:next(k)
  self.s = self.s * 16807 % 2147483647
  return self.s % k + 1
end

local Map = {}
Map.__index = Map

function Map.new()
  local cells = {}
  for i = 1, WIDTH * HEIGHT do cells[i] = WALL end
  return setmetatable({ cells = cells, rooms = {} }, Map)
end

local function index(x, y) return (y - 1) * WIDTH + x end

function Map:get(x, y) return self.cells[index(x, y)] end
function Map:set(x, y, t) self.cells[index(x, y)] = t end
function Map:walkable(x, y)
  return x >= 1 and y >= 1 and x <= WIDTH and y <= HEIGHT and self:get(x, y) ~= WALL
end

function Map:carve(x1, y1, x2, y2)
  for y = math.min(y1, y2), math.max(y1, y2) do
    for x = math.min(x1, x2), math.max(x1, x2) do
      self:set(x, y, FLOOR)
    end
  end
end

local function overlaps(a, b)
  return a.x <= b.x + b.w and b.x <= a.x + a.w and a.y <= b.y + b.h and b.y <= a.y + a.h
end

function Map:generate(rng)
  for _ = 1, 30 do
    local room = { w = 3 + rng:next(7), h = 2 + rng:next(5) }
    room.x = 1 + rng:next(WIDTH - room.w - 2)
    room.y = 1 + rng:next(HEIGHT - room.h - 2)
    local free = true
    for _, other in ipairs(self.rooms) do
      if overlaps(room, other) then free = false; break end
    end
    if free then
      room.cx = room.x + math.floor(room.w / 2)
      room.cy = room.y + math.floor(room.h / 2)
      self:carve(room.x, room.y, room.x + room.w - 1, room.y + room.h - 1)
      local prev = self.rooms[#self.rooms]
      if prev then
        self:carve(prev.cx, prev.cy, room.cx, prev.cy)
        self:carve(room.cx, prev.cy, room.cx, room.cy)
      end
      self.rooms[#self.rooms + 1] = room
    end
  end
  local last = self.rooms[#self.rooms]
  self:set(last.cx, last.cy, STAIRS)
  return last.cx, last.cy
end

local DIRS = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }

-- breadth first distances from one cell; used by the hero and by all monsters
function Map:distances(x, y)
  local dist = { [index(x, y)] = 0 }
  local queue, head = { { x, y } }, 1
  while head <= #queue do
    local cx, cy = queue[head][1], queue[head][2]
    head = head + 1
    local d = dist[index(cx, cy)] + 1
    for _, dir in ipairs(DIRS) do
      local nx, ny = cx + dir[1], cy + dir[2]
      if self:walkable(nx, ny) and not dist[index(nx, ny)] then
        dist[index(nx, ny)] = d
        queue[#queue + 1] = { nx, ny }
      end
    end
  end
  return dist
end

local KINDS = {
  { name = "rat", hp = 6, power = 2, xp = 3, sight = 6 },
  { name = "goblin", hp = 12, power = 4, xp = 8, sight = 9 },
  { name = "orc", hp = 22, power = 6, xp = 18, sight = 8 },
  { name = "wraith", hp = 18, power = 9, xp = 30, sight = 12 },
}

local function step(map, who, dist, occupied, better)
  local bx, by, bd = who.x, who.y, dist[index(who.x, who.y)]
  for i = 1, #DIRS do
    local nx, ny = who.x + DIRS[i][1], who.y + DIRS[i][2]
    local d = dist[index(nx, ny)]
    if d and not occupied[index(nx, ny)] and better(d, bd) then
      bx, by, bd = nx, ny, d
    end
  end
  occupied[index(who.x, who.y)] = nil
  who.x, who.y = bx, by
  occupied[index(bx, by)] = who
end

local function closer(a, b) return a < b end
local function farther(a, b) return a > b end

local rng = Random.new(20240117)
local hero = { hp = 60, max = 60, power = 7, xp = 0, level = 1, potions = 2 }
local tally = { turns = 0, kills = {}, deaths = 0, damage = 0 }

local function attack(attacker, target)
  local hit = rng:next(attacker.power)
  target.hp = target.hp - hit
  tally.damage = tally.damage + hit
  return target.hp <= 0
end

local function playLevel(depth)
  local map = Map.new()
  local sx, sy = map:generate(rng)
  local start = map.rooms[1]
  hero.x, hero.y = start.cx, start.cy
  local monsters, occupied = {}, { [index(hero.x, hero.y)] = hero }
  for r = 2, #map.rooms do
    local room = map.rooms[r]
    for _ = 1, rng:next(2) do
      local kind = KINDS[math.min(#KINDS, rng:next(2 + math.floor(depth % 12 / 4)))]
      local x, y = room.x + rng:next(room.w) - 1, room.y + rng:next(room.h) - 1
      if not occupied[index(x, y)] then
        local m = { x = x, y = y, hp = kind.hp, power = kind.power, kind = kind, state = "sleep" }
        monsters[#monsters + 1] = m
        occupied[index(x, y)] = m
      end
    end
  end
  local toStairs = map:distances(sx, sy)
  for _ = 1, 400 do
    tally.turns = tally.turns + 1
    local target
    for _, dir in ipairs(DIRS) do
      local other = occupied[index(hero.x + dir[1], hero.y + dir[2])]
      if other and other.hp > 0 and (not target or other.hp < target.hp) then target = other end
    end
    if hero.hp < hero.max / 3 and hero.potions > 0 then
      hero.potions = hero.potions - 1
      hero.hp = math.min(hero.max, hero.hp + 30)
    elseif target then
      if attack(hero, target) then
        occupied[index(target.x, target.y)] = nil
        local name = target.kind.name
        tally.kills[name] = (tally.kills[name] or 0) + 1
        hero.xp = hero.xp + target.kind.xp
        if hero.xp >= hero.level * 100 then
          hero.xp = hero.xp - hero.level * 100
          hero.level = hero.level + 1
          hero.max, hero.power = hero.max + 6, hero.power + 1
          hero.hp = hero.max
        end
        if rng:next(6) == 1 then hero.potions = hero.potions + 1 end
      end
    else
      step(map, hero, toStairs, occupied, closer)
      if map:get(hero.x, hero.y) == STAIRS then return true end
    end

    local toHero = map:distances(hero.x, hero.y)
    for _, m in ipairs(monsters) do
      if m.hp > 0 then
        local d = toHero[index(m.x, m.y)]
        if m.state == "sleep" and d <= m.kind.sight then
          m.state = "chase"
        elseif m.state == "chase" and m.hp < m.kind.hp / 4 then
          m.state = "flee"
        end
        if m.state ~= "sleep" and d == 1 then
          if attack(m, hero) then return false end
        elseif m.state == "chase" then
          step(map, m, toHero, occupied, closer)
        elseif m.state == "flee" then
          step(map, m, toHero, occupied, farther)
        end
      end
    end
    if tally.turns % 8 == 0 and hero.hp < hero.max then hero.hp = hero.hp + 1 end
  end
  return true
end

local reached = 0
for depth = 1, n do
  if playLevel(depth) then
    reached = reached + 1
  else
    tally.deaths = tally.deaths + 1
    hero.hp, hero.potions = hero.max, 2
  end
end

local parts = {}
for _, kind in ipairs(KINDS) do
  parts[#parts + 1] = kind.name .. "=" .. string.format("%d", tally.kills[kind.name] or 0)
end
assert(reached + tally.deaths == n)
print(string.format("levels %d cleared %d deaths %d turns %d damage %d", n, reached, tally.deaths, tally.turns, tally.damage))
print(string.format("hero level %d xp %d potions %d seed %d", hero.level, hero.xp, hero.potions, rng.s))
print("kills " .. table.concat(parts, " "))
