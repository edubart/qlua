-- A discrete-event simulation of a bank with 100 branches, each a
-- multi-server queue with tellers who take periodic breaks, serving N
-- customers per branch: a binary-heap priority queue holds event tables
-- ordered by time, handlers pop events, update the state and schedule new
-- events, and statistics are accumulated along the way.
-- Stresses: heap operations on tables of tables, dispatch through a table of
-- handler functions, float arithmetic, short-lived event objects.

local N = tonumber(arg and arg[1]) or 1500

---------------------------------------------------------------- priority queue

local EventQueue = {}
EventQueue.__index = EventQueue

function EventQueue.new()
  return setmetatable({ heap = {}, size = 0, seq = 0 }, EventQueue)
end

-- Events with equal times come out in insertion order.
local function before(a, b)
  if a.time ~= b.time then
    return a.time < b.time
  end
  return a.seq < b.seq
end

function EventQueue:push(event)
  self.seq = self.seq + 1
  event.seq = self.seq
  local heap = self.heap
  local i = self.size + 1
  self.size = i
  while i > 1 do
    local parent = math.floor(i / 2)
    if before(event, heap[parent]) then
      heap[i] = heap[parent]
      i = parent
    else
      break
    end
  end
  heap[i] = event
end

function EventQueue:pop()
  local heap, size = self.heap, self.size
  if size == 0 then
    return nil
  end
  local top = heap[1]
  local last = heap[size]
  heap[size] = nil
  size = size - 1
  self.size = size
  if size > 0 then
    local i = 1
    while true do
      local child = 2 * i
      if child > size then break end
      if child < size and before(heap[child + 1], heap[child]) then
        child = child + 1
      end
      if before(heap[child], last) then
        heap[i] = heap[child]
        i = child
      else
        break
      end
    end
    heap[i] = last
  end
  return top
end

---------------------------------------------------------------- randomness

local seed = 20240607
local function uniform()
  seed = (seed * 16807) % 2147483647
  return seed / 2147483647
end

local function exponential(mean)
  return -mean * math.log(1 - uniform())
end

---------------------------------------------------------------- the model

-- Many branches share one clock and one event queue.
local world = { now = 0.0, events = EventQueue.new(), events_handled = 0 }

local function schedule(delay, kind, branch, data)
  world.events:push({ time = world.now + delay, kind = kind, branch = branch, data = data })
end

local Branch = {}
Branch.__index = Branch

function Branch.new(id, tellers, customers)
  return setmetatable({
    id = id,
    free_tellers = tellers,
    tellers = tellers,
    waiting = {}, wait_head = 1, wait_tail = 0,
    customers_left = customers,
    on_break = false,
    -- statistics
    served = 0,
    total_wait = 0.0,
    max_wait = 0.0,
    max_queue = 0,
    queue_area = 0.0, -- integral of the queue length over time
    last_change = 0.0,
    balked = 0,
  }, Branch)
end

function Branch:queue_length()
  return self.wait_tail - self.wait_head + 1
end

function Branch:account_queue()
  self.queue_area = self.queue_area + self:queue_length() * (world.now - self.last_change)
  self.last_change = world.now
end

function Branch:start_service(customer)
  local wait = world.now - customer.arrived
  self.total_wait = self.total_wait + wait
  if wait > self.max_wait then
    self.max_wait = wait
  end
  self.free_tellers = self.free_tellers - 1
  schedule(exponential(customer.work), "departure", self, customer)
end

function Branch:serve_waiting()
  while self.free_tellers > 0 and not self.on_break and self:queue_length() > 0 do
    self:account_queue()
    local customer = self.waiting[self.wait_head]
    self.waiting[self.wait_head] = nil
    self.wait_head = self.wait_head + 1
    self:start_service(customer)
  end
end

local handlers = {}

function handlers.arrival(branch)
  if branch.customers_left > 0 then
    branch.customers_left = branch.customers_left - 1
    schedule(exponential(1.0), "arrival", branch)
  end
  local customer = { arrived = world.now, work = 2.0 + 4.0 * uniform() }
  if branch.free_tellers > 0 and not branch.on_break then
    branch:start_service(customer)
  elseif branch:queue_length() >= 40 then
    branch.balked = branch.balked + 1 -- the line is too long; the customer leaves
  else
    branch:account_queue()
    branch.wait_tail = branch.wait_tail + 1
    branch.waiting[branch.wait_tail] = customer
    if branch:queue_length() > branch.max_queue then
      branch.max_queue = branch:queue_length()
    end
  end
end

function handlers.departure(branch, _)
  branch.served = branch.served + 1
  branch.free_tellers = branch.free_tellers + 1
  branch:serve_waiting()
end

-- Every 500 time units the tellers take a short break: no new services start.
function handlers.break_start(branch)
  branch.on_break = true
  schedule(20.0, "break_end", branch)
end

function handlers.break_end(branch)
  branch.on_break = false
  branch:serve_waiting()
  if branch.customers_left > 0 then
    schedule(480.0, "break_start", branch)
  end
end

local function run()
  while true do
    local event = world.events:pop()
    if not event then break end
    if event.time < world.now then
      error("event out of order")
    end
    world.now = event.time
    world.events_handled = world.events_handled + 1
    handlers[event.kind](event.branch, event.data)
  end
end

---------------------------------------------------------------- main

local BRANCHES = 100
local branches = {}
for i = 1, BRANCHES do
  -- branches differ in size; the arrival rate is the same everywhere
  local b = Branch.new(i, 4 + i % 3, N)
  branches[i] = b
  schedule(uniform(), "arrival", b)
  schedule(480.0 + i, "break_start", b)
end
run()

local served, balked, max_queue, total_wait, max_wait, area = 0, 0, 0, 0.0, 0.0, 0.0
for _, b in ipairs(branches) do
  if b.served + b.balked ~= N + 1 or b:queue_length() ~= 0 or b.free_tellers ~= b.tellers then
    error("customers lost at branch " .. b.id)
  end
  served = served + b.served
  balked = balked + b.balked
  total_wait = total_wait + b.total_wait
  if b.max_queue > max_queue then max_queue = b.max_queue end
  if b.max_wait > max_wait then max_wait = b.max_wait end
  area = area + b.queue_area
end

print(string.format("eventsim %d %d %d %d %.6f %.6f %.6f",
  world.events_handled, served, balked, max_queue,
  total_wait / served, max_wait, area / world.now))
