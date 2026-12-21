-- Caching utilities: a generic memoize(f) keyed on its varargs (keys built
-- by concatenation), and an LRU cache (doubly linked list + hash table)
-- with hit/miss statistics. Exercised by memoized recursive functions
-- (lattice paths, edit distance between strings) and by a simulated
-- request workload with a skewed key distribution in front of a slow
-- "backend" function.

local N = tonumber(arg and arg[1]) or 400000  -- number of requests

local format, concat, select = string.format, table.concat, select
local unpack = table.unpack or unpack

local seed = 4711
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

---------------------------------------------------------------- memoize

local NIL = {}   -- sentinel so that nil results are cached too

local function memoize(f)
  local cache = {}
  local stats = { hits = 0, misses = 0 }
  local function key_of(...)
    local n = select("#", ...)
    if n == 1 then return tostring((...)) end
    local parts = { ... }
    for i = 1, n do parts[i] = tostring(parts[i]) end
    return concat(parts, "\0")
  end
  local function wrapper(...)
    local k = key_of(...)
    local v = cache[k]
    if v ~= nil then
      stats.hits = stats.hits + 1
      if v == NIL then return nil end
      return v
    end
    stats.misses = stats.misses + 1
    v = f(...)
    if v == nil then cache[k] = NIL else cache[k] = v end
    return v
  end
  return wrapper, stats, function() cache = {} end
end

---------------------------------------------------------------- LRU

local LRU = {}
LRU.__index = LRU

function LRU.new(capacity)
  local head, tail = {}, {}
  head.next, tail.prev = tail, head
  return setmetatable({ capacity = capacity, size = 0, map = {}, head = head,
                        tail = tail, hits = 0, misses = 0, evictions = 0 }, LRU)
end

local function unlink(node)
  node.prev.next = node.next
  node.next.prev = node.prev
end

function LRU:push_front(node)
  local first = self.head.next
  node.prev, node.next = self.head, first
  first.prev = node
  self.head.next = node
end

function LRU:get(key)
  local node = self.map[key]
  if not node then
    self.misses = self.misses + 1
    return nil
  end
  self.hits = self.hits + 1
  unlink(node)
  self:push_front(node)
  return node.value
end

function LRU:put(key, value)
  local node = self.map[key]
  if node then
    node.value = value
    unlink(node)
    self:push_front(node)
    return
  end
  if self.size >= self.capacity then
    local victim = self.tail.prev
    unlink(victim)
    self.map[victim.key] = nil
    self.size = self.size - 1
    self.evictions = self.evictions + 1
  end
  node = { key = key, value = value }
  self.map[key] = node
  self:push_front(node)
  self.size = self.size + 1
end

function LRU:check()
  -- walk the list both ways and compare with the map
  local count, node = 0, self.head.next
  while node ~= self.tail do
    count = count + 1
    assert(self.map[node.key] == node, "LRU map/list mismatch")
    assert(node.next.prev == node, "LRU broken back link")
    node = node.next
  end
  assert(count == self.size, "LRU size mismatch")
end

-- cache-aside helper: wrap any function with an LRU
local function cached(f, capacity)
  local lru = LRU.new(capacity)
  return function(key)
    local v = lru:get(key)
    if v == nil then
      v = f(key)
      lru:put(key, v)
    end
    return v
  end, lru
end

---------------------------------------------------------------- workloads

-- number of monotone lattice paths, memoized recursion (exact up to 2^53)
local paths
local paths_stats
paths, paths_stats = memoize(function(x, y)
  if x == 0 or y == 0 then return 1 end
  return paths(x - 1, y) + paths(x, y - 1)
end)

-- edit distance between two strings, memoized on suffix positions
local function edit_distance(a, b)
  local d
  d = memoize(function(i, j)
    if i > #a then return #b - j + 1 end
    if j > #b then return #a - i + 1 end
    if a:sub(i, i) == b:sub(j, j) then return d(i + 1, j + 1) end
    local x, y, z = d(i + 1, j), d(i, j + 1), d(i + 1, j + 1)
    local m = x
    if y < m then m = y end
    if z < m then m = z end
    return m + 1
  end)
  return d(1, 1)
end

-- the slow backend: builds a "user profile" record from an id
local backend_calls = 0
local function load_profile(id)
  backend_calls = backend_calls + 1
  local tags = {}
  for i = 1, 3 + id % 5 do tags[i] = "t" .. ((id * i) % 97) end
  return { id = id, name = "user" .. id, score = (id * 7919) % 10007, tags = tags }
end

local function render(profile, variant)
  return profile.name .. ":" .. variant .. ":" .. concat(profile.tags, ",")
end

---------------------------------------------------------------- main

assert(paths(16, 16) == 601080390, "lattice paths self-test")
assert(edit_distance("kitten", "sitting") == 3, "edit distance self-test")

local total_paths = 0
for i = 1, 25 do total_paths = (total_paths + paths(i, 25 - i + 5)) % 1000000007 end

local ed_sum = 0
local letters = { "a", "c", "g", "t" }
for k = 1, 12 do
  local s1, s2 = {}, {}
  for i = 1, 30 + rand(20) do s1[i] = letters[rand(4) + 1] end
  for i = 1, 30 + rand(20) do s2[i] = letters[rand(4) + 1] end
  ed_sum = ed_sum + edit_distance(concat(s1), concat(s2))
end

-- request workload: skewed ids, a profile LRU in front of the backend and a
-- memoized renderer keyed on (id, variant)
local get_profile, lru = cached(load_profile, 500)
local render_memo, render_stats, render_reset = memoize(function(id, variant)
  return render(get_profile(id), variant)
end)
local variants = { "html", "json", "text" }
local bytes, score = 0, 0
for r = 1, N do
  local id
  local k = rand(100)
  if k < 60 then id = rand(200)          -- hot set
  elseif k < 90 then id = rand(3000)     -- warm set
  else id = rand(100000) end             -- long tail
  local p = get_profile(id)
  score = (score + p.score) % 1000000007
  if r % 4 == 0 then
    local s = render_memo(id, variants[r % 3 + 1])
    bytes = bytes + #s
  end
  if r % 50000 == 0 then
    lru:check()
    render_reset()   -- invalidate the render cache now and then
  end
end
lru:check()
assert(lru.misses == backend_calls, "every miss must reach the backend")

print(format("memoize requests=%d paths=%d paths_hits=%d paths_misses=%d edit=%d lru_hits=%d lru_misses=%d evictions=%d render_hits=%d render_misses=%d bytes=%d score=%d",
  N, total_paths, paths_stats.hits, paths_stats.misses, ed_sum, lru.hits, lru.misses,
  lru.evictions, render_stats.hits, render_stats.misses, bytes, score))
