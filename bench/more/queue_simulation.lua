--@ numeric small=900
-- Discrete-event simulation of service desks: customers arrive at random and
-- wait in one line for the first free clerk (M/M/c). Events come from a binary
-- heap ordered by time. Mean waits are compared with Erlang's formula.

local customers = tonumber(arg and arg[1]) or 130000

---------------------------------------------------------------- random numbers
local Stream = {}
Stream.__index = Stream

function Stream.new(seed) return setmetatable({ s = seed }, Stream) end

function Stream:exponential(rate)
  self.s = (self.s * 16807) % 2147483647
  return -math.log(self.s / 2147483647) / rate
end

------------------------------------------------------------------- event heap
local Heap = {}
Heap.__index = Heap

function Heap.new() return setmetatable({ size = 0 }, Heap) end

function Heap:push(event)
  local i = self.size + 1
  self.size = i
  while i > 1 do
    local parent = math.floor(i / 2)
    if self[parent].time <= event.time then break end
    self[i] = self[parent]
    i = parent
  end
  self[i] = event
end

function Heap:pop()
  local top, last = self[1], self[self.size]
  self[self.size] = nil
  self.size = self.size - 1
  local n, i = self.size, 1
  if n == 0 then return top end
  while 2 * i <= n do
    local child = 2 * i
    if child < n and self[child + 1].time < self[child].time then child = child + 1 end
    if last.time <= self[child].time then break end
    self[i] = self[child]
    i = child
  end
  self[i] = last
  return top
end

------------------------------------------------------------------- simulation
local Office = {}
Office.__index = Office

function Office.new(clerks, arrival_rate, service_rate, seed)
  return setmetatable({
    free = clerks, clerks = clerks,
    arrival_rate = arrival_rate, service_rate = service_rate,
    arrivals = Stream.new(seed), services = Stream.new(seed * 31 + 7),
    events = Heap.new(), now = 0,
    line = {}, first = 1, last = 0,
    arrived = 0, served = 0, waited = 0, longest = 0,
    line_area = 0, busy_time = 0,
  }, Office)
end

function Office:schedule(kind, delay)
  self.events:push({ kind = kind, time = self.now + delay })
end

function Office:serve(arrival_time)
  local wait = self.now - arrival_time
  self.waited = self.waited + wait
  if wait > self.longest then self.longest = wait end
  self.free = self.free - 1
  local duration = self.services:exponential(self.service_rate)
  self.busy_time = self.busy_time + duration
  self:schedule("departure", duration)
end

local handlers = {}

function handlers.arrival(office, limit)
  office.arrived = office.arrived + 1
  if office.free > 0 then
    office:serve(office.now)
  else
    office.last = office.last + 1
    office.line[office.last] = office.now
  end
  if office.arrived < limit then
    office:schedule("arrival", office.arrivals:exponential(office.arrival_rate))
  end
end

function handlers.departure(office)
  office.free = office.free + 1
  office.served = office.served + 1
  if office.first <= office.last then
    local arrival_time = office.line[office.first]
    office.line[office.first] = nil
    office.first = office.first + 1
    office:serve(arrival_time)
  end
end

function Office:run(limit)
  self:schedule("arrival", 0)
  while self.events.size > 0 do
    local event = self.events:pop()
    if event.time < self.now then error("time runs backwards") end
    self.line_area = self.line_area + (event.time - self.now) * (self.last - self.first + 1)
    self.now = event.time
    handlers[event.kind](self, limit)
  end
  if self.served ~= limit or self.free ~= self.clerks then error("customers got lost") end
  -- Little's law holds exactly for a run that starts and ends empty
  if math.abs(self.line_area - self.waited) > 1e-6 * (1 + self.waited) then error("Little's law fails") end
end

-- expected wait in the line by Erlang's C formula
local function expected_wait(c, lambda, mu)
  local load = lambda / mu
  local term, sum = 1, 0
  for k = 0, c - 1 do
    sum = sum + term
    term = term * load / (k + 1)
  end
  local queued = term * c / (c - load)
  return queued / (sum + queued) / (c * mu - lambda)
end

for i, setting in ipairs({ { 1, 0.7 }, { 3, 2.4 }, { 12, 10 } }) do
  local clerks, rate = setting[1], setting[2]
  local office = Office.new(clerks, rate, 1, 1000 + i)
  office:run(customers)
  local mean, theory = office.waited / customers, expected_wait(clerks, rate, 1)
  if customers >= 50000 and math.abs(mean - theory) > 0.15 * theory then error("far from the theory") end
  print(string.format("%2d clerks: wait %.5f (theory %.5f), longest %.4f, busy %.4f",
    clerks, mean, theory, office.longest, office.busy_time / (office.now * clerks)))
end
