--@ other small=419
-- An evening in a restaurant: guests, waiters and cooks are coroutines that sleep,
-- wait for signals and share limited things; an event bus feeds the statistics.

local GUESTS = tonumber(arg and arg[1]) or 22000

------------------------------------------------ event bus

local Bus = {}
Bus.__index = Bus
function Bus.new() return setmetatable({ handlers = {} }, Bus) end
function Bus:on(name, handler)
  local list = self.handlers[name] or {}
  self.handlers[name] = list
  list[#list + 1] = handler
  return function()
    for i, h in ipairs(list) do
      if h == handler then table.remove(list, i) break end
    end
  end
end
function Bus:emit(name, ...)
  for _, h in ipairs(self.handlers[name] or {}) do h(...) end
end

------------------------------------------------ scheduler

local Clock = { now = 0, heap = {}, serial = 0 }

local function earlier(a, b)
  return a.at < b.at or a.at == b.at and a.serial < b.serial
end

function Clock:push(at, co, value)
  self.serial = self.serial + 1
  local heap, item = self.heap, { at = at, serial = self.serial, co = co, value = value }
  local i = #heap + 1
  while i > 1 do
    local parent = math.floor(i / 2)
    if not earlier(item, heap[parent]) then break end
    heap[i] = heap[parent]
    i = parent
  end
  heap[i] = item
end

function Clock:pop()
  local heap = self.heap
  local first, last = heap[1], table.remove(heap)
  if #heap == 0 then return first end
  local i, n = 1, #heap
  while i * 2 <= n do
    local child = i * 2
    if child < n and earlier(heap[child + 1], heap[child]) then child = child + 1 end
    if not earlier(heap[child], last) then break end
    heap[i] = heap[child]
    i = child
  end
  heap[i] = last
  return first
end

function Clock:run()
  while #self.heap > 0 do
    local item = self:pop()
    self.now = item.at
    local ok, err = coroutine.resume(item.co, item.value)
    if not ok then error(err, 0) end
  end
end

local function spawn(fn, ...)
  local args = { ... }
  Clock:push(Clock.now, coroutine.create(function() fn((table.unpack or unpack)(args)) end))
end

local function sleep(minutes)
  Clock:push(Clock.now + minutes, coroutine.running())
  coroutine.yield()
end

------------------------------------------------ things to wait for

-- a queue with blocking take; patience limits the wait
local Channel = {}
Channel.__index = Channel
function Channel.new(...) return setmetatable({ items = { ... }, waiting = {} }, Channel) end
function Channel:put(item)
  while #self.waiting > 0 do
    local w = table.remove(self.waiting, 1)
    if not w.gone then
      w.served = true
      Clock:push(Clock.now, w.co, item)
      return
    end
  end
  self.items[#self.items + 1] = item
end
function Channel:take(patience)
  if #self.items > 0 then return table.remove(self.items, 1) end
  local w = { co = coroutine.running() }
  self.waiting[#self.waiting + 1] = w
  if patience then
    spawn(function()
      sleep(patience)
      if not w.served then
        w.gone = true
        Clock:push(Clock.now, w.co, nil)
      end
    end)
  end
  return coroutine.yield()
end

------------------------------------------------ the restaurant

local seed = 1789
local function random(a, b)
  seed = (seed * 16807) % 2147483647
  return a + seed % (b - a + 1)
end

local menu = {
  { name = "soup", minutes = 4, price = 650 }, { name = "omelette", minutes = 7, price = 1150 },
  { name = "trout", minutes = 14, price = 2100 }, { name = "stew", minutes = 6, price = 1750 },
  { name = "pancake", minutes = 5, price = 800 },
}

local bus = Bus.new()
local tables, orders, kitchen = Channel.new(), Channel.new(), Channel.new()
for i = 1, 14 do tables:put({ number = i, served = 0 }) end

local function guest(id)
  local arrived = Clock.now
  local seat = tables:take(random(10, 45))
  if not seat then
    bus:emit("left", id, Clock.now - arrived)
    return
  end
  local spent = 0
  for course = 1, random(1, 3) do
    sleep(random(2, 6))
    local reply = Channel.new()
    orders:put({ guest = id, dish = menu[random(1, #menu)], reply = reply, at = Clock.now })
    local dish = reply:take()
    spent = spent + dish.price
    bus:emit("eaten", dish, course)
    sleep(random(8, 20))
  end
  seat.served = seat.served + 1
  bus:emit("paid", id, spent, Clock.now - arrived)
  tables:put(seat)
end

local function waiter()
  while true do
    local order = orders:take()
    sleep(1)
    kitchen:put(order)
  end
end

local function cook(skill)
  while true do
    local order = kitchen:take()
    sleep(math.max(1, order.dish.minutes - skill))
    bus:emit("cooked", order, Clock.now - order.at)
    order.reply:put(order.dish)
  end
end

local stats = { income = 0, left = 0, slowest = 0, stay = 0, dishes = {}, sum = 0 }
bus:on("left", function(id) stats.left = stats.left + 1; stats.sum = (stats.sum + id) % 1000003 end)
bus:on("eaten", function(dish) stats.dishes[dish.name] = (stats.dishes[dish.name] or 0) + 1 end)
bus:on("cooked", function(_, wait) stats.slowest = math.max(stats.slowest, wait) end)
bus:on("paid", function(id, spent, stay)
  stats.income, stats.stay = stats.income + spent, stats.stay + stay
  stats.sum = (stats.sum * 31 + id * 7 + spent + stay) % 1000003
end)
local off
off = bus:on("paid", function(id, spent)
  print(string.format("first bill: guest %d pays %d", id, spent))
  off()
end)

for _ = 1, 3 do spawn(waiter) end
for skill = 0, 3 do spawn(cook, skill) end
spawn(function()
  for id = 1, GUESTS do
    spawn(guest, id)
    sleep(random(0, 5))
  end
end)
Clock:run()

local paid = GUESTS - stats.left
for _, d in ipairs(menu) do print(string.format("%-9s %6d", d.name, stats.dishes[d.name] or 0)) end
print(string.format("%d guests, %d left hungry, income %d, mean stay %.4f, slowest dish %d", GUESTS, stats.left,
  stats.income, stats.stay / paid, stats.slowest))
print(string.format("closed at minute %d, checksum %d", Clock.now, stats.sum))
