--@ other small=209
-- Map viewer that loads tiles through a cache. Three eviction policies share a base
-- class and are compared on the same trail of user movements.

local STEPS = tonumber(arg and arg[1]) or 9000

local Cache = {}
Cache.__index = Cache

function Cache:new(name, capacity, loader)
  local o = setmetatable({}, self)
  o.name, o.capacity, o.loader = name, capacity, loader
  o.items, o.size, o.hits, o.misses, o.evicted = {}, 0, 0, 0, 0
  o.listeners = {}
  if o.setup then o:setup() end
  return o
end

function Cache:onEvict(fn) table.insert(self.listeners, fn) end

function Cache:get(key)
  local entry = self.items[key]
  if entry then
    self.hits = self.hits + 1
    self:touched(entry)
    return entry.value
  end
  self.misses = self.misses + 1
  local value, err = self.loader(key)
  if value == nil then return nil, err end
  if self.size >= self.capacity then self:evict() end
  entry = { key = key, value = value }
  self.items[key] = entry
  self.size = self.size + 1
  self:added(entry)
  return value
end

function Cache:evict()
  local victim = self:victim()
  self.items[victim.key] = nil
  self.size = self.size - 1
  self.evicted = self.evicted + 1
  for _, fn in ipairs(self.listeners) do fn(victim.key, victim.value) end
end

function Cache:ratio() return 100 * self.hits / (self.hits + self.misses) end

-- first in, first out: a ring of keys
local Fifo = setmetatable({}, { __index = Cache })
Fifo.__index = Fifo
function Fifo:setup() self.queue, self.head, self.tail = {}, 1, 0 end
function Fifo:touched() end
function Fifo:added(entry)
  self.tail = self.tail + 1
  self.queue[self.tail] = entry
end
function Fifo:victim()
  local e = self.queue[self.head]
  self.queue[self.head] = nil
  self.head = self.head + 1
  return e
end

-- least recently used: doubly linked list with a sentinel
local Lru = setmetatable({}, { __index = Cache })
Lru.__index = Lru
local function unlink(e)
  e.prev.next, e.next.prev = e.next, e.prev
end
function Lru:setup()
  local s = {}
  s.next, s.prev = s, s
  self.list = s
end
function Lru:added(e)
  local s = self.list
  e.prev, e.next = s, s.next
  s.next.prev = e
  s.next = e
end
function Lru:touched(e)
  unlink(e)
  self:added(e)
end
function Lru:victim()
  local e = self.list.prev
  unlink(e)
  return e
end

-- least frequently used, oldest first among equals: binary heap
local Lfu = setmetatable({}, { __index = Cache })
Lfu.__index = Lfu
function Lfu:setup() self.heap, self.clock = {}, 0 end
local function before(a, b)
  if a.uses ~= b.uses then return a.uses < b.uses end
  return a.stamp < b.stamp
end
function Lfu:place(e, i)
  self.heap[i] = e
  e.slot = i
end
function Lfu:up(e)
  local heap, i = self.heap, e.slot
  while i > 1 do
    local p = math.floor(i / 2)
    if not before(e, heap[p]) then break end
    self:place(heap[p], i)
    i = p
  end
  self:place(e, i)
end
function Lfu:down(e)
  local heap, i = self.heap, e.slot
  while true do
    local c = i * 2
    if heap[c + 1] and before(heap[c + 1], heap[c]) then c = c + 1 end
    if not heap[c] or not before(heap[c], e) then break end
    self:place(heap[c], i)
    i = c
  end
  self:place(e, i)
end
function Lfu:added(e)
  self.clock = self.clock + 1
  e.uses, e.stamp = 1, self.clock
  self:place(e, #self.heap + 1)
  self:up(e)
end
function Lfu:touched(e)
  self.clock = self.clock + 1
  e.uses, e.stamp = e.uses + 1, self.clock
  self:down(e)
end
function Lfu:victim()
  local first = self.heap[1]
  local last = table.remove(self.heap)
  if last ~= first then
    last.slot = 1
    self:down(last)
  end
  return first
end

local function loadTile(key)
  local zoom, x, y = key:match("^(%d+)/(%-?%d+)/(%-?%d+)$")
  zoom, x, y = tonumber(zoom), tonumber(x), tonumber(y)
  local span = 2 ^ zoom
  if x < 0 or y < 0 or x >= span or y >= span then return nil, "outside the map" end
  local h = (x * 7349 + y * 9151 + zoom * 101) % 65521
  return { label = string.format("tile-%04x", h), bytes = 2000 + h % 9000 }
end

local seed = 60607
local function random(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

-- the user drags, zooms, and now and then goes back to a bookmark
local function movements(count)
  local view, trail = { z = 10, x = 512, y = 340 }, {}
  local marks = { { z = 12, x = 2050, y = 1377 }, { z = 9, x = 260, y = 171 }, { z = 6, x = 1, y = 62 } }
  for i = 1, count do
    local r = random(100)
    if r < 78 then
      view = { z = view.z, x = view.x + random(3) - 1, y = view.y + random(3) - 1 }
    elseif r < 86 and view.z < 15 then
      view = { z = view.z + 1, x = view.x * 2, y = view.y * 2 }
    elseif r < 94 and view.z > 4 then
      view = { z = view.z - 1, x = math.floor(view.x / 2), y = math.floor(view.y / 2) }
    else
      view = marks[random(#marks) + 1]
    end
    trail[i] = view
  end
  return trail
end

local trail = movements(STEPS)
local sum = 0
for _, class in ipairs { { Fifo, "fifo" }, { Lru, "lru" }, { Lfu, "lfu" } } do
  local cache = class[1]:new(class[2], 160, loadTile)
  local traffic, outside = 0, 0
  cache:onEvict(function(key, tile) sum = (sum * 17 + #key + tile.bytes) % 1000000007 end)
  for _, v in ipairs(trail) do
    for dy = 0, 2 do
      for dx = 0, 3 do
        local tile = cache:get(string.format("%d/%d/%d", v.z, v.x + dx, v.y + dy))
        if tile then traffic = traffic + tile.bytes else outside = outside + 1 end
      end
    end
  end
  print(string.format("%-5s hits %7d (%.3f%%) evicted %6d outside %d shown %d bytes", cache.name, cache.hits,
    cache:ratio(), cache.evicted, outside, traffic))
  sum = (sum + traffic) % 1000000007
end
print(string.format("checksum %d", sum))
