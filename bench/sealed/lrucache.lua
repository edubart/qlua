-- LRU cache with a size budget and expiry (hash map plus doubly linked list),
-- used in front of a slow page store by a skewed stream of requests.

local Cache = {}
Cache.__index = Cache

function Cache.new(budget, options)
  options = options or {}
  local head = {}          -- sentinel: head.next is the most recent entry
  head.next, head.prev = head, head
  return setmetatable({
    budget = budget,
    ttl = options.ttl or math.huge,
    onEvict = options.onEvict,
    used = 0, count = 0,
    map = {}, head = head,
    hits = 0, misses = 0, expired = 0, evicted = 0,
  }, Cache)
end

local function unlink(entry)
  entry.prev.next = entry.next
  entry.next.prev = entry.prev
end

local function pushFront(head, entry)
  entry.next, entry.prev = head.next, head
  head.next.prev = entry
  head.next = entry
end

function Cache:remove(entry)
  unlink(entry)
  self.map[entry.key] = nil
  self.used = self.used - entry.size
  self.count = self.count - 1
end

function Cache:get(key, now)
  local entry = self.map[key]
  if not entry then
    self.misses = self.misses + 1
    return nil
  end
  if now - entry.time > self.ttl then
    self:remove(entry)
    self.expired = self.expired + 1
    self.misses = self.misses + 1
    return nil
  end
  self.hits = self.hits + 1
  unlink(entry)
  pushFront(self.head, entry)
  return entry.value
end

function Cache:put(key, value, size, now)
  local entry = self.map[key]
  if entry then self:remove(entry) end
  entry = { key = key, value = value, size = size, time = now }
  self.map[key] = entry
  pushFront(self.head, entry)
  self.used = self.used + size
  self.count = self.count + 1
  while self.used > self.budget and self.count > 1 do
    local victim = self.head.prev
    self:remove(victim)
    self.evicted = self.evicted + 1
    if self.onEvict then self.onEvict(victim.key, victim.value) end
  end
end

function Cache:invalidate(key)
  local entry = self.map[key]
  if entry then self:remove(entry) end
  return entry ~= nil
end

-- Entries from most to least recently used
function Cache:entries()
  local entry = self.head
  return function()
    entry = entry.next
    if entry ~= self.head then return entry.key, entry.value end
  end
end

------------------------------------------------------------------ the store
local store = { reads = 0, version = {} }

function store.load(key, id)
  store.reads = store.reads + 1
  local version = store.version[key] or 1
  return { id = id, version = version, title = "Page " .. id }, 200 + id * 37 % 1800
end

function store.save(key)
  store.version[key] = (store.version[key] or 1) + 1
end

local seed = 31415
local function random(n)
  seed = seed * 16807 % 2147483647
  return seed % n + 1
end

-- Popular pages come up far more often than the rest
local function pickPage()
  local r = random(100)
  if r <= 60 then return random(40)
  elseif r <= 90 then return random(400)
  end
  return random(5000)
end

local N = tonumber(arg and arg[1]) or 580000
local dropped = 0
local cache = Cache.new(400000, {
  ttl = 20000,
  onEvict = function(_, page) dropped = (dropped + page.id * page.version) % 1000003 end,
})

local served = 0
for now = 1, N do
  local id = pickPage()
  local key = "page:" .. id
  if random(50) == 1 then
    store.save(key)
    cache:invalidate(key)
  else
    local page = cache:get(key, now)
    if not page then
      local size
      page, size = store.load(key, id)
      cache:put(key, page, size, now)
    end
    served = (served + page.version * #page.title) % 1000003
  end
end

local order, position = 0, 0
for _, page in cache:entries() do
  position = position + 1
  order = (order * 31 + page.id * position) % 1000003
end
print(string.format("lrucache hits=%d misses=%d expired=%d evicted=%d reads=%d left=%d served=%d dropped=%d order=%d",
  cache.hits, cache.misses, cache.expired, cache.evicted, store.reads, cache.count, served, dropped, order))
