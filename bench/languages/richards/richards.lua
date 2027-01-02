-- The names follow the JavaScript version of Octane, without its bit sets.
local ID_IDLE, ID_WORKER, ID_HANDLER_A, ID_HANDLER_B, ID_DEVICE_A, ID_DEVICE_B = 1, 2, 3, 4, 5, 6
local KIND_DEVICE, KIND_WORK = 0, 1
local DATA_SIZE = 4
local COUNT = 10000

-- Lua 5.5 has operators for bits, LuaJIT has functions.
local bxor, rshift
if jit then
  local bit = require "bit"
  bxor, rshift = bit.bxor, bit.rshift
else
  bxor, rshift = load "return function(a, b) return a ~ b end, function(a, n) return a >> n end" ()
end

local function class()
  local c = {}
  c.__index = c
  return c
end

local Packet = class()

function Packet.new(link, id, kind)
  local a2 = {}
  for i = 1, DATA_SIZE do a2[i] = 0 end
  return setmetatable({ link = link, id = id, kind = kind, a1 = 0, a2 = a2 }, Packet)
end

function Packet:addTo(queue)
  self.link = nil
  if queue == nil then return self end
  local last = queue
  while last.link ~= nil do last = last.link end
  last.link = self
  return queue
end

local Task = class()

function Task.new(link, id, priority, queue, work)
  return setmetatable({
    link = link, id = id, priority = priority, queue = queue, work = work,
    pending = queue ~= nil, waiting = true, holding = false,
  }, Task)
end

function Task:isHeldOrSuspended()
  return self.holding or (not self.pending and self.waiting)
end

function Task:takePacket()
  local packet = self.queue
  self.queue = packet.link
  self.waiting = false
  self.pending = self.queue ~= nil
  return packet
end

function Task:run()
  local packet = nil
  if self.pending and self.waiting and not self.holding then packet = self:takePacket() end
  return self.work:run(packet)
end

function Task:checkPriorityAdd(task, packet)
  if self.queue == nil then
    self.queue = packet
    self.pending = true
    if self.priority > task.priority then return self end
  else
    self.queue = packet:addTo(self.queue)
  end
  return task
end

local IdleWork = class()

function IdleWork.new(scheduler, v1, count)
  return setmetatable({ scheduler = scheduler, v1 = v1, count = count }, IdleWork)
end

function IdleWork:run(packet)
  self.count = self.count - 1
  if self.count == 0 then return self.scheduler:holdCurrent() end
  if self.v1 % 2 == 0 then
    self.v1 = rshift(self.v1, 1)
    return self.scheduler:release(ID_DEVICE_A)
  end
  self.v1 = bxor(rshift(self.v1, 1), 0xD008)
  return self.scheduler:release(ID_DEVICE_B)
end

local DeviceWork = class()

function DeviceWork.new(scheduler)
  return setmetatable({ scheduler = scheduler, held = nil }, DeviceWork)
end

function DeviceWork:run(packet)
  if packet == nil then
    if self.held == nil then return self.scheduler:suspendCurrent() end
    local held = self.held
    self.held = nil
    return self.scheduler:queue(held)
  end
  self.held = packet
  return self.scheduler:holdCurrent()
end

local WorkerWork = class()

function WorkerWork.new(scheduler, handler, letter)
  return setmetatable({ scheduler = scheduler, handler = handler, letter = letter }, WorkerWork)
end

function WorkerWork:run(packet)
  if packet == nil then return self.scheduler:suspendCurrent() end
  if self.handler == ID_HANDLER_A then
    self.handler = ID_HANDLER_B
  else
    self.handler = ID_HANDLER_A
  end
  packet.id = self.handler
  packet.a1 = 0
  for i = 1, DATA_SIZE do
    self.letter = self.letter + 1
    if self.letter > 26 then self.letter = 1 end
    packet.a2[i] = self.letter
  end
  return self.scheduler:queue(packet)
end

local HandlerWork = class()

function HandlerWork.new(scheduler)
  return setmetatable({ scheduler = scheduler, works = nil, devices = nil }, HandlerWork)
end

function HandlerWork:run(packet)
  if packet ~= nil then
    if packet.kind == KIND_WORK then
      self.works = packet:addTo(self.works)
    else
      self.devices = packet:addTo(self.devices)
    end
  end
  local work = self.works
  if work ~= nil then
    local count = work.a1
    if count < DATA_SIZE then
      local device = self.devices
      if device ~= nil then
        self.devices = device.link
        device.a1 = work.a2[count + 1]
        work.a1 = count + 1
        return self.scheduler:queue(device)
      end
    else
      self.works = work.link
      return self.scheduler:queue(work)
    end
  end
  return self.scheduler:suspendCurrent()
end

local Scheduler = class()

function Scheduler.new()
  return setmetatable({
    queueCount = 0, holdCount = 0, blocks = {}, list = nil, current = nil, currentId = nil,
  }, Scheduler)
end

function Scheduler:addTask(id, priority, queue, work)
  self.list = Task.new(self.list, id, priority, queue, work)
  self.blocks[id] = self.list
end

function Scheduler:schedule()
  self.current = self.list
  while self.current ~= nil do
    if self.current:isHeldOrSuspended() then
      self.current = self.current.link
    else
      self.currentId = self.current.id
      self.current = self.current:run()
    end
  end
end

function Scheduler:release(id)
  local task = self.blocks[id]
  if task == nil then return task end
  task.holding = false
  if task.priority > self.current.priority then return task end
  return self.current
end

function Scheduler:holdCurrent()
  self.holdCount = self.holdCount + 1
  self.current.holding = true
  return self.current.link
end

function Scheduler:suspendCurrent()
  self.current.waiting = true
  return self.current
end

function Scheduler:queue(packet)
  local task = self.blocks[packet.id]
  if task == nil then return task end
  self.queueCount = self.queueCount + 1
  packet.link = nil
  packet.id = self.currentId
  return task:checkPriorityAdd(self.current, packet)
end

local function richards()
  local scheduler = Scheduler.new()
  scheduler:addTask(ID_IDLE, 0, nil, IdleWork.new(scheduler, 1, COUNT))
  scheduler.list.waiting = false

  local queue = Packet.new(nil, ID_WORKER, KIND_WORK)
  queue = Packet.new(queue, ID_WORKER, KIND_WORK)
  scheduler:addTask(ID_WORKER, 1000, queue, WorkerWork.new(scheduler, ID_HANDLER_A, 0))

  queue = Packet.new(nil, ID_DEVICE_A, KIND_DEVICE)
  queue = Packet.new(queue, ID_DEVICE_A, KIND_DEVICE)
  queue = Packet.new(queue, ID_DEVICE_A, KIND_DEVICE)
  scheduler:addTask(ID_HANDLER_A, 2000, queue, HandlerWork.new(scheduler))

  queue = Packet.new(nil, ID_DEVICE_B, KIND_DEVICE)
  queue = Packet.new(queue, ID_DEVICE_B, KIND_DEVICE)
  queue = Packet.new(queue, ID_DEVICE_B, KIND_DEVICE)
  scheduler:addTask(ID_HANDLER_B, 3000, queue, HandlerWork.new(scheduler))

  scheduler:addTask(ID_DEVICE_A, 4000, nil, DeviceWork.new(scheduler))
  scheduler:addTask(ID_DEVICE_B, 5000, nil, DeviceWork.new(scheduler))
  scheduler:schedule()
  return scheduler.queueCount, scheduler.holdCount
end

local queued, held = 0, 0
for _ = 1, tonumber(arg[1]) do
  local q, h = richards()
  queued = queued + q
  held = held + h
end
print(string.format("%d %d", queued, held))
