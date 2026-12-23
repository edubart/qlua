--@ other small=1
-- Richards: Martin Richards' OS-kernel simulation benchmark, in OOP style
-- (metatable classes, method calls). Standard configuration: Count = 10000,
-- expected qpkt count 23246 and hold count 9297 per run.

local N = tonumber(arg and arg[1]) or 38

local COUNT = 10000
local EXPECTED_QUEUE_COUNT = 23246
local EXPECTED_HOLD_COUNT = 9297

local ID_IDLE, ID_WORKER, ID_HANDLER_A, ID_HANDLER_B, ID_DEVICE_A, ID_DEVICE_B =
  1, 2, 3, 4, 5, 6
local KIND_DEVICE, KIND_WORK = 0, 1
local DATA_SIZE = 4

local function class()
  local c = {}
  c.__index = c
  return c
end

-- The idle task's 16-bit shift register computes (v1 >> 1) ~ 0xD008. Without
-- bitwise operators (Lua 5.1 syntax), the xor with the constant 0xD008 is done
-- by flipping its four set bits (3, 12, 14, 15); values stay integers.
local XOR_BITS = { 8, 4096, 16384, 32768 }
local floor = math.floor
local function xor_d008(x)
  for i = 1, #XOR_BITS do
    local bit = XOR_BITS[i]
    if x % (bit + bit) >= bit then x = x - bit else x = x + bit end
  end
  return x
end

---------------------------------------------------------------- Packet
local Packet = class()

function Packet.new(link, id, kind)
  local a2 = {}
  for i = 1, DATA_SIZE do a2[i] = 0 end
  return setmetatable({ link = link, id = id, kind = kind, a1 = 0, a2 = a2 }, Packet)
end

function Packet:addTo(queue)
  self.link = nil
  if queue == nil then return self end
  local next = queue
  local peek = next.link
  while peek ~= nil do
    next = peek
    peek = next.link
  end
  next.link = self
  return queue
end

---------------------------------------------------------------- TaskControlBlock
local Tcb = class()

function Tcb.new(link, id, priority, queue, task)
  return setmetatable({
    link = link, id = id, priority = priority, queue = queue, task = task,
    packetPending = queue ~= nil, taskWaiting = true, taskHolding = false,
  }, Tcb)
end

function Tcb:setRunning()
  self.packetPending, self.taskWaiting, self.taskHolding = false, false, false
end

function Tcb:markAsNotHeld() self.taskHolding = false end
function Tcb:markAsHeld() self.taskHolding = true end
function Tcb:markAsSuspended() self.taskWaiting = true end
function Tcb:markAsRunnable() self.packetPending = true end

function Tcb:isHeldOrSuspended()
  return self.taskHolding or (self.taskWaiting and not self.packetPending)
end

function Tcb:isSuspendedRunnable()
  return self.packetPending and self.taskWaiting and not self.taskHolding
end

function Tcb:run()
  local packet = nil
  if self:isSuspendedRunnable() then
    packet = self.queue
    self.queue = packet.link
    if self.queue == nil then
      self:setRunning()
    else
      self.packetPending, self.taskWaiting, self.taskHolding = true, false, false
    end
  end
  return self.task:run(packet)
end

function Tcb:checkPriorityAdd(task, packet)
  if self.queue == nil then
    self.queue = packet
    self:markAsRunnable()
    if self.priority > task.priority then return self end
  else
    self.queue = packet:addTo(self.queue)
  end
  return task
end

---------------------------------------------------------------- Tasks
local IdleTask = class()
function IdleTask.new(scheduler, v1, count)
  return setmetatable({ scheduler = scheduler, v1 = v1, count = count }, IdleTask)
end
function IdleTask:run(packet)
  self.count = self.count - 1
  if self.count == 0 then return self.scheduler:holdCurrent() end
  local v1 = self.v1
  if v1 % 2 == 0 then
    self.v1 = floor(v1 / 2)
    return self.scheduler:release(ID_DEVICE_A)
  else
    self.v1 = xor_d008(floor(v1 / 2))
    return self.scheduler:release(ID_DEVICE_B)
  end
end

local DeviceTask = class()
function DeviceTask.new(scheduler)
  return setmetatable({ scheduler = scheduler, v1 = nil }, DeviceTask)
end
function DeviceTask:run(packet)
  if packet == nil then
    local v = self.v1
    if v == nil then return self.scheduler:suspendCurrent() end
    self.v1 = nil
    return self.scheduler:queue(v)
  else
    self.v1 = packet
    return self.scheduler:holdCurrent()
  end
end

local WorkerTask = class()
function WorkerTask.new(scheduler, v1, v2)
  return setmetatable({ scheduler = scheduler, v1 = v1, v2 = v2 }, WorkerTask)
end
function WorkerTask:run(packet)
  if packet == nil then return self.scheduler:suspendCurrent() end
  if self.v1 == ID_HANDLER_A then
    self.v1 = ID_HANDLER_B
  else
    self.v1 = ID_HANDLER_A
  end
  packet.id = self.v1
  packet.a1 = 0
  local a2 = packet.a2
  for i = 1, DATA_SIZE do
    local v2 = self.v2 + 1
    if v2 > 26 then v2 = 1 end
    self.v2 = v2
    a2[i] = v2
  end
  return self.scheduler:queue(packet)
end

local HandlerTask = class()
function HandlerTask.new(scheduler)
  return setmetatable({ scheduler = scheduler, v1 = nil, v2 = nil }, HandlerTask)
end
function HandlerTask:run(packet)
  if packet ~= nil then
    if packet.kind == KIND_WORK then
      self.v1 = packet:addTo(self.v1)
    else
      self.v2 = packet:addTo(self.v2)
    end
  end
  local work = self.v1
  if work ~= nil then
    local count = work.a1
    if count < DATA_SIZE then
      local dev = self.v2
      if dev ~= nil then
        self.v2 = dev.link
        dev.a1 = work.a2[count + 1]
        work.a1 = count + 1
        return self.scheduler:queue(dev)
      end
    else
      self.v1 = work.link
      return self.scheduler:queue(work)
    end
  end
  return self.scheduler:suspendCurrent()
end

---------------------------------------------------------------- Scheduler
local Scheduler = class()

function Scheduler.new()
  return setmetatable({
    queueCount = 0, holdCount = 0, blocks = {},
    list = nil, currentTcb = nil, currentId = nil,
  }, Scheduler)
end

function Scheduler:addTask(id, priority, queue, task)
  self.currentTcb = Tcb.new(self.list, id, priority, queue, task)
  self.list = self.currentTcb
  self.blocks[id] = self.currentTcb
end

function Scheduler:addIdleTask(id, priority, queue, count)
  self:addTask(id, priority, queue, IdleTask.new(self, 1, count))
  self.currentTcb:setRunning()
end

function Scheduler:addWorkerTask(id, priority, queue)
  self:addTask(id, priority, queue, WorkerTask.new(self, ID_HANDLER_A, 0))
end

function Scheduler:addHandlerTask(id, priority, queue)
  self:addTask(id, priority, queue, HandlerTask.new(self))
end

function Scheduler:addDeviceTask(id, priority, queue)
  self:addTask(id, priority, queue, DeviceTask.new(self))
end

function Scheduler:schedule()
  self.currentTcb = self.list
  while self.currentTcb ~= nil do
    local tcb = self.currentTcb
    if tcb:isHeldOrSuspended() then
      self.currentTcb = tcb.link
    else
      self.currentId = tcb.id
      self.currentTcb = tcb:run()
    end
  end
end

function Scheduler:release(id)
  local tcb = self.blocks[id]
  if tcb == nil then return nil end
  tcb:markAsNotHeld()
  if tcb.priority > self.currentTcb.priority then
    return tcb
  end
  return self.currentTcb
end

function Scheduler:holdCurrent()
  self.holdCount = self.holdCount + 1
  self.currentTcb:markAsHeld()
  return self.currentTcb.link
end

function Scheduler:suspendCurrent()
  self.currentTcb:markAsSuspended()
  return self.currentTcb
end

function Scheduler:queue(packet)
  local t = self.blocks[packet.id]
  if t == nil then return nil end
  self.queueCount = self.queueCount + 1
  packet.link = nil
  packet.id = self.currentId
  return t:checkPriorityAdd(self.currentTcb, packet)
end

---------------------------------------------------------------- driver
local function runRichards()
  local s = Scheduler.new()
  s:addIdleTask(ID_IDLE, 0, nil, COUNT)

  local q = Packet.new(nil, ID_WORKER, KIND_WORK)
  q = Packet.new(q, ID_WORKER, KIND_WORK)
  s:addWorkerTask(ID_WORKER, 1000, q)

  q = Packet.new(nil, ID_DEVICE_A, KIND_DEVICE)
  q = Packet.new(q, ID_DEVICE_A, KIND_DEVICE)
  q = Packet.new(q, ID_DEVICE_A, KIND_DEVICE)
  s:addHandlerTask(ID_HANDLER_A, 2000, q)

  q = Packet.new(nil, ID_DEVICE_B, KIND_DEVICE)
  q = Packet.new(q, ID_DEVICE_B, KIND_DEVICE)
  q = Packet.new(q, ID_DEVICE_B, KIND_DEVICE)
  s:addHandlerTask(ID_HANDLER_B, 3000, q)

  s:addDeviceTask(ID_DEVICE_A, 4000, nil)
  s:addDeviceTask(ID_DEVICE_B, 5000, nil)

  s:schedule()
  return s.queueCount, s.holdCount
end

local totalQueue, totalHold = 0, 0
local qc, hc
for _ = 1, N do
  qc, hc = runRichards()
  if qc ~= EXPECTED_QUEUE_COUNT or hc ~= EXPECTED_HOLD_COUNT then
    error(string.format("richards: bad counts %d %d", qc, hc))
  end
  totalQueue = totalQueue + qc
  totalHold = totalHold + hc
end

print(string.format("richards %d %d %d %d", qc, hc, totalQueue, totalHold))
