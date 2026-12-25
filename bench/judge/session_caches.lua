--@ other small=3242
-- Compares cache policies for a session store: a base class with statistics and
-- subclasses for LRU, time-to-live and least-frequently-used eviction.

local REQUESTS = tonumber(arg and arg[1]) or 160000

local Cache = {}
Cache.__index = Cache

local function extend(base)
  local sub = setmetatable({}, { __index = base })
  sub.__index = sub
  sub.super = base
  return sub
end

function Cache.construct(class, name, capacity)
  local self = setmetatable({}, class)
  self.name, self.capacity = name, capacity
  self.size, self.hits, self.misses, self.evictions = 0, 0, 0, 0
  self.entries = {}
  self.listeners = {}
  return self
end

function Cache:onEvict(fn) table.insert(self.listeners, fn) end

function Cache:evict(entry)
  self.entries[entry.key] = nil
  self.size = self.size - 1
  self.evictions = self.evictions + 1
  for _, fn in ipairs(self.listeners) do fn(entry.key, entry.value) end
end

function Cache:fetch(key, now, load)
  local e = self.entries[key]
  if e and self:valid(e, now) then
    self.hits = self.hits + 1
    self:touched(e, now)
    return e.value
  end
  self.misses = self.misses + 1
  if e then
    self:unlink(e)
    self:evict(e)
  end
  local value = load(key)
  if self.size >= self.capacity then self:makeRoom(now) end
  e = { key = key, value = value }
  self.entries[key] = e
  self.size = self.size + 1
  self:added(e, now)
  return value
end

function Cache:valid() return true end
function Cache:ratio() return self.hits / (self.hits + self.misses) end

---- LRU: circular doubly linked list with a sentinel
local LruCache = extend(Cache)
function LruCache.new(name, capacity)
  local self = Cache.construct(LruCache, name, capacity)
  local s = {}
  s.prev, s.next = s, s
  self.sentinel = s
  return self
end
function LruCache:unlink(e) e.prev.next, e.next.prev = e.next, e.prev end
function LruCache:added(e)
  local s = self.sentinel
  e.prev, e.next = s, s.next
  s.next.prev = e
  s.next = e
end
function LruCache:touched(e, now)
  self:unlink(e)
  self:added(e, now)
end
function LruCache:makeRoom()
  local oldest = self.sentinel.prev
  self:unlink(oldest)
  self:evict(oldest)
end

---- LRU whose entries also expire
local ExpiringCache = extend(LruCache)
function ExpiringCache.new(name, capacity, ttl)
  local self = setmetatable(LruCache.new(name, capacity), ExpiringCache)
  self.ttl, self.expired = ttl, 0
  return self
end
function ExpiringCache:added(e, now)
  e.deadline = e.deadline or now + self.ttl
  self.super.added(self, e, now)
end
function ExpiringCache:valid(e, now)
  if e.deadline > now then return true end
  self.expired = self.expired + 1
  return false
end

---- LFU: buckets by use count
local LfuCache = extend(Cache)
function LfuCache.new(name, capacity)
  local self = Cache.construct(LfuCache, name, capacity)
  self.buckets, self.lowest = {}, 1
  return self
end
function LfuCache:place(e, count)
  local b = self.buckets[count]
  if not b then
    b = { first = 1, last = 0, live = 0 }
    self.buckets[count] = b
  end
  b.last = b.last + 1
  b.live = b.live + 1
  b[b.last] = e
  e.count, e.slot = count, b.last
end
function LfuCache:unlink(e)
  local b = self.buckets[e.count]
  b[e.slot] = false
  b.live = b.live - 1
  if b.live == 0 then self.buckets[e.count] = nil end
end
function LfuCache:added(e)
  self:place(e, 1)
  self.lowest = 1
end
function LfuCache:touched(e)
  local old = e.count
  self:unlink(e)
  if self.lowest == old and not self.buckets[old] then self.lowest = old + 1 end
  self:place(e, old + 1)
end
function LfuCache:makeRoom()
  local b = self.buckets[self.lowest]
  while not b[b.first] do
    b[b.first] = nil
    b.first = b.first + 1
  end
  local victim = b[b.first]
  self:unlink(victim)
  self:evict(victim)
end

local seed = 5150
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

-- a few very active users, a drifting group, and occasional crawlers
local function nextUser(i)
  local r = rand(100)
  if r < 45 then return "user:" .. rand(60) end
  if r < 85 then return "user:" .. (1000 + math.floor(i / 200) * 5 + rand(150)) end
  return "bot:" .. rand(20000)
end

local loads = 0
local function loadSession(key)
  loads = loads + 1
  return { owner = key, visits = 0, cart = {} }
end

local caches = {
  LruCache.new("lru", 200),
  ExpiringCache.new("ttl", 200, 5000),
  LfuCache.new("lfu", 200),
}
local lostVisits = {}
for i, c in ipairs(caches) do
  lostVisits[i] = 0
  c:onEvict(function(key, session)
    lostVisits[i] = lostVisits[i] + session.visits
    if key:sub(1, 4) == "bot:" then c.bots = (c.bots or 0) + 1 end
  end)
end

for i = 1, REQUESTS do
  local key = nextUser(i)
  for _, c in ipairs(caches) do
    local session = c:fetch(key, i, loadSession)
    session.visits = session.visits + 1
    if i % 10 == 0 then session.cart[#session.cart % 5 + 1] = i end
  end
end

for i, c in ipairs(caches) do
  print(string.format("%s size=%d hit=%.4f evicted=%d bots=%d lost=%d", c.name, c.size, c:ratio(), c.evictions, c.bots or 0, lostVisits[i]))
end
print(string.format("loads %d expired %d", loads, caches[2].expired))
