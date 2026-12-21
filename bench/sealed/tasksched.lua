-- Cooperative scheduler: tasks are coroutines that sleep on a virtual clock
-- and talk through bounded channels.  The load is a small order pipeline.

local Scheduler = {}
Scheduler.__index = Scheduler

function Scheduler.new()
  return setmetatable({ now = 0, ready = {}, first = 1, last = 0, sleeping = nil, switches = 0 }, Scheduler)
end

function Scheduler:wake(task, value)
  self.last = self.last + 1
  task.value = value
  self.ready[self.last] = task
end

function Scheduler:spawn(name, fn, ...)
  local args, n = { ... }, select("#", ...)
  local unpack = table.unpack or unpack
  local task = { name = name }
  task.co = coroutine.create(function() return fn(self, unpack(args, 1, n)) end)
  self:wake(task)
  return task
end

-- Sleeping tasks are kept in a list sorted by wake-up time
function Scheduler:sleep(delay)
  local entry = { time = self.now + delay, task = self.current }
  local node = self.sleeping
  if not node or entry.time < node.time then
    entry.next = node
    self.sleeping = entry
  else
    while node.next and node.next.time <= entry.time do node = node.next end
    entry.next, node.next = node.next, entry
  end
  return coroutine.yield()
end

function Scheduler:run()
  while true do
    while self.first <= self.last do
      local task = self.ready[self.first]
      self.ready[self.first] = nil
      self.first = self.first + 1
      self.current = task
      self.switches = self.switches + 1
      local ok, err = coroutine.resume(task.co, task.value)
      if not ok then error(task.name .. ": " .. tostring(err)) end
    end
    local entry = self.sleeping
    if not entry then return end
    self.now = entry.time
    while entry and entry.time <= self.now do
      self:wake(entry.task)
      entry = entry.next
    end
    self.sleeping = entry
  end
end

local Channel = {}
Channel.__index = Channel

function Channel.new(sched, capacity)
  return setmetatable({ sched = sched, capacity = capacity, items = {}, readers = {}, writers = {} }, Channel)
end

function Channel:send(item)
  while #self.items >= self.capacity do
    table.insert(self.writers, self.sched.current)
    coroutine.yield()
  end
  table.insert(self.items, item)
  local reader = table.remove(self.readers, 1)
  if reader then self.sched:wake(reader) end
end

-- Returns nil once the channel is closed and drained
function Channel:receive()
  while #self.items == 0 do
    if self.closed then return nil end
    table.insert(self.readers, self.sched.current)
    coroutine.yield()
  end
  local item = table.remove(self.items, 1)
  local writer = table.remove(self.writers, 1)
  if writer then self.sched:wake(writer) end
  return item
end

function Channel:close()
  self.closed = true
  for _, reader in ipairs(self.readers) do self.sched:wake(reader) end
  self.readers = {}
end

---------------------------------------------------------------- pipeline
local function customer(sched, id, count, orders)
  for i = 1, count do
    sched:sleep((id * 7 + i * 3) % 11 + 1)
    orders:send { customer = id, number = i, amount = (id * 31 + i * 17) % 90 + 10, placed = sched.now }
  end
end

local function clerk(sched, speed, orders, packed)
  while true do
    local order = orders:receive()
    if not order then break end
    sched:sleep(speed + order.amount % 3)
    order.fee = math.floor(order.amount * speed / 10)
    packed:send(order)
  end
end

local function shipper(sched, packed, totals)
  for order in function() return packed:receive() end do
    totals.count = totals.count + 1
    totals.amount = totals.amount + order.amount + order.fee
    totals.waited = totals.waited + sched.now - order.placed
    totals.check = (totals.check * 31 + order.customer * 1000 + order.number) % 1000003
  end
end

local function simulate(customers, perCustomer)
  local sched = Scheduler.new()
  local orders, packed = Channel.new(sched, 8), Channel.new(sched, 4)
  local totals = { count = 0, amount = 0, waited = 0, check = 0 }
  local open, clerks = customers, 5
  for id = 1, customers do
    sched:spawn("customer" .. id, function(...)
      customer(...)
      open = open - 1
      if open == 0 then orders:close() end
    end, id, perCustomer, orders)
  end
  for i = 1, 5 do
    sched:spawn("clerk" .. i, function(...)
      clerk(...)
      clerks = clerks - 1
      if clerks == 0 then packed:close() end
    end, i % 3 + 1, orders, packed)
  end
  sched:spawn("shipper", shipper, packed, totals)
  sched:run()
  return sched, totals
end

local N = tonumber(arg and arg[1]) or 135
local switches, clock, amount, waited, check = 0, 0, 0, 0, 0
for round = 1, N do
  local sched, totals = simulate(10 + round % 10, 60)
  switches, clock = switches + sched.switches, clock + sched.now
  amount, waited = amount + totals.amount, waited + totals.waited
  check = (check * 7 + totals.check + totals.count) % 1000003
end
print(string.format("tasksched switches=%d clock=%d amount=%d waited=%d check=%d",
  switches, clock, amount, waited, check))
