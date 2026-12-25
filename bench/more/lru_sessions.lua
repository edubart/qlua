--@ other small=1000
-- A web shop's session store: an LRU cache (hash plus doubly linked list) that
-- holds many live sessions with their carts, while each request makes a few
-- short-lived tables. Evicted sessions are saved as strings and parsed again.

local requests = tonumber(arg and arg[1]) or 170000

local function LRU(capacity, on_evict)
  local cache = { size = 0, hits = 0, misses = 0 }
  local entries = {}
  local head, tail = {}, {}        -- sentinels
  head.next, tail.prev = tail, head

  local function unlink(e)
    e.prev.next, e.next.prev = e.next, e.prev
  end

  local function link_first(e)
    e.prev, e.next = head, head.next
    head.next.prev = e
    head.next = e
  end

  function cache.get(key)
    local e = entries[key]
    if not e then
      cache.misses = cache.misses + 1
      return nil
    end
    cache.hits = cache.hits + 1
    unlink(e)
    link_first(e)
    return e.value
  end

  function cache.put(key, value)
    local e = { key = key, value = value }
    entries[key] = e
    link_first(e)
    cache.size = cache.size + 1
    if cache.size > capacity then
      local oldest = tail.prev
      unlink(oldest)
      entries[oldest.key] = nil
      cache.size = cache.size - 1
      on_evict(oldest.key, oldest.value)
    end
  end

  -- Iterates from the most to the least recently used.
  function cache.each()
    local e = head
    return function()
      e = e.next
      if e ~= tail then return e.key, e.value end
    end
  end

  return cache
end

local function save(session)
  local parts = { session.user, string.format("%d", session.visits) }
  for _, item in ipairs(session.cart) do
    parts[#parts + 1] = string.format("%s:%d:%d", item.sku, item.quantity, item.cents)
  end
  return table.concat(parts, ";")
end

local function load_session(text)
  local user, visits, rest = text:match("^([^;]*);(%d+)(.*)$")
  local session = { user = user, visits = tonumber(visits), cart = {} }
  for sku, quantity, cents in rest:gmatch(";([^:]+):(%d+):(%d+)") do
    table.insert(session.cart, { sku = sku, quantity = tonumber(quantity), cents = tonumber(cents) })
  end
  return session
end

local seed = 5150
local function random(k)
  seed = seed * 16807 % 2147483647
  return seed % k
end

local products = {}
for i = 1, 500 do
  products[i] = { sku = string.format("P%03d", i), cents = 199 + random(9000), stock = 0, sold = 0 }
end

local disk, writes = {}, 0
local people = math.floor(requests / 6) + 10
local cache = LRU(math.floor(people / 3), function(user, session)
  disk[user] = save(session)
  writes = writes + 1
end)

local handlers = {}

function handlers.add(request, session)
  local product = products[request.product]
  for _, item in ipairs(session.cart) do
    if item.sku == product.sku then
      item.quantity = item.quantity + 1
      return { status = 200, items = #session.cart }
    end
  end
  table.insert(session.cart, { sku = product.sku, quantity = 1, cents = product.cents })
  return { status = 201, items = #session.cart }
end

function handlers.remove(_, session)
  local item = table.remove(session.cart, 1)
  return { status = item and 200 or 404, items = #session.cart, removed = item and item.quantity }
end

local by_sku = {}
for _, p in ipairs(products) do by_sku[p.sku] = p end

function handlers.checkout(_, session)
  local total = 0
  for _, item in ipairs(session.cart) do
    total = total + item.quantity * item.cents
    by_sku[item.sku].sold = by_sku[item.sku].sold + item.quantity
  end
  session.cart = {}
  return { status = total > 0 and 200 or 409, items = 0, total = total }
end

local actions = { "add", "add", "add", "add", "add", "remove", "checkout" }
local statuses, revenue, added, removed = {}, 0, 0, 0

for _ = 1, requests do
  -- some people come much more often than others
  local range = random(3) == 0 and people or math.floor(people / 8) + 1
  local request = {
    user = "user" .. string.format("%d", random(range)),
    action = actions[random(#actions) + 1],
    product = random(#products) + 1,
  }
  local session = cache.get(request.user)
  if not session then
    local saved = disk[request.user]
    session = saved and load_session(saved) or { user = request.user, visits = 0, cart = {} }
    cache.put(request.user, session)
  end
  session.visits = session.visits + 1
  local response = handlers[request.action](request, session)
  statuses[response.status] = (statuses[response.status] or 0) + 1
  revenue = revenue + (response.total or 0)
  removed = removed + (response.removed or 0)
  if request.action == "add" then added = added + 1 end
end

-- Everything that was added is in a cart, removed or sold.
local length, visits, left, hash = 0, 0, 0, 0
local function account(session)
  visits = visits + session.visits
  for _, item in ipairs(session.cart) do left = left + item.quantity end
end
for user, session in cache.each() do
  length = length + 1
  disk[user] = nil
  account(session)
  hash = (hash * 31 + session.visits * 7 + #session.cart) % 1000000007
end
for _, text in pairs(disk) do account(load_session(text)) end
local sold, income = 0, 0
for _, p in ipairs(products) do
  sold = sold + p.sold
  income = income + p.sold * p.cents
end
if length ~= cache.size or visits ~= requests then error("sessions got lost") end
if added ~= removed + sold + left or income ~= revenue then error("goods got lost") end

print(string.format("%d live sessions, %d hits, %d misses, %d saved", length, cache.hits, cache.misses, writes))
print(string.format("sold %d for %d.%02d, status 200: %d, 201: %d, 404: %d, 409: %d", sold,
  math.floor(revenue / 100), revenue % 100, statuses[200], statuses[201], statuses[404], statuses[409]))
print(string.format("hash %d", hash))
