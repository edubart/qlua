--@ other small=2394
-- Cooperative job scheduler built on coroutines: sleeping tasks, bounded
-- channels, a worker pool, retries of failing jobs and a small run report.

local JOBS = tonumber(arg and arg[1]) or 130000

local unpack = table.unpack or unpack

local Scheduler = {}
Scheduler.__index = Scheduler

function Scheduler.new()
  return setmetatable({ ready = {}, head = 1, tail = 0, sleepers = {}, now = 0, switches = 0, live = 0, crashed = {} }, Scheduler)
end

function Scheduler:enqueue(task, ...)
  self.tail = self.tail + 1
  self.ready[self.tail] = { task = task, args = { ... } }
end

function Scheduler:spawn(name, fn, ...)
  local task = { name = name, co = coroutine.create(fn) }
  self.live = self.live + 1
  self:enqueue(task, ...)
  return task
end

function Scheduler:sleepUntil(time, task)
  local list = self.sleepers
  local lo, hi = 1, #list + 1
  while lo < hi do
    local mid = math.floor((lo + hi) / 2)
    if list[mid].time <= time then hi = mid else lo = mid + 1 end
  end
  table.insert(list, lo, { time = time, task = task })
end

function Scheduler:step()
  local entry = self.ready[self.head]
  self.ready[self.head] = nil
  self.head = self.head + 1
  local task = entry.task
  self.switches = self.switches + 1
  self.current = task
  local ok, op, a = coroutine.resume(task.co, unpack(entry.args))
  if not ok then
    self.live = self.live - 1
    self.crashed[#self.crashed + 1] = task.name
  elseif coroutine.status(task.co) == "dead" then
    self.live = self.live - 1
  elseif op == "sleep" then
    self:sleepUntil(self.now + a, task)
  elseif op == "yield" then
    self:enqueue(task)
  end -- "wait": someone else holds the task and will wake it
end

function Scheduler:run()
  while true do
    while self.head <= self.tail do self:step() end
    local nextUp = table.remove(self.sleepers)
    if not nextUp then break end
    self.now = nextUp.time
    self:enqueue(nextUp.task)
  end
end

local function sleep(t) return coroutine.yield("sleep", t) end

local Channel = {}
Channel.__index = Channel
function Channel.new(sched, limit)
  return setmetatable({ sched = sched, limit = limit, items = {}, readers = {}, writers = {}, closed = false }, Channel)
end
function Channel:send(...)
  while #self.items >= self.limit do
    table.insert(self.writers, self.sched.current)
    coroutine.yield("wait")
  end
  table.insert(self.items, { ... })
  local r = table.remove(self.readers, 1)
  if r then self.sched:enqueue(r) end
end
function Channel:receive()
  while #self.items == 0 do
    if self.closed then return nil end
    table.insert(self.readers, self.sched.current)
    coroutine.yield("wait")
  end
  local item = table.remove(self.items, 1)
  local w = table.remove(self.writers, 1)
  if w then self.sched:enqueue(w) end
  return unpack(item)
end
function Channel:close()
  self.closed = true
  for _, r in ipairs(self.readers) do self.sched:enqueue(r) end
  self.readers = {}
end

local handlers = {}
function handlers.resize(job)
  sleep(3 + job.size % 7)
  return job.size * 2
end
function handlers.checksum(job)
  local h = job.id
  for c in job.payload:gmatch(".") do h = (h * 33 + c:byte()) % 65521 end
  return h
end
function handlers.fetch(job)
  sleep(5)
  if (job.id + job.attempts) % 4 == 0 then error("timeout", 0) end
  return #job.payload
end
function handlers.rename(job)
  return #(job.payload:reverse():gsub("%d+", "#"))
end

local kinds = { "resize", "checksum", "fetch", "rename", "checksum" }
local sched = Scheduler.new()
local queue, results = Channel.new(sched, 16), Channel.new(sched, 8)

local function producer()
  local s = 17
  for id = 1, JOBS do
    s = (s * 16807) % 2147483647
    queue:send({ id = id, kind = id % 4000 == 0 and "paint" or kinds[s % #kinds + 1], size = s % 100, attempts = 0,
      payload = string.format("file-%05d-%s", s % 100000, ("x"):rep(s % 9)) })
    if id % 50 == 0 then sleep(1) end
  end
  queue:close()
end

local running = 0
local function worker(index)
  running = running + 1
  for job in function() return queue:receive() end do
    local ok, value
    repeat
      job.attempts = job.attempts + 1
      ok, value = pcall(function() return handlers[job.kind](job) end)
      if not ok and value == "timeout" then sleep(2 ^ job.attempts) end
    until ok or job.attempts == 3
    results:send(index, job.kind, ok, ok and value or 0, job.attempts)
  end
  running = running - 1
  if running == 0 then results:close() end
end

local stats, hash = {}, 0
local function collector()
  while true do
    local index, kind, ok, value, attempts = results:receive()
    if not index then break end
    local s = stats[kind]
    if not s then s = { done = 0, failed = 0, tries = 0 }; stats[kind] = s end
    if ok then s.done = s.done + 1 else s.failed = s.failed + 1 end
    s.tries = s.tries + attempts
    hash = (hash * 29 + index * 7 + value) % 1000000007
  end
end

sched:spawn("collector", collector)
for i = 1, 10 do sched:spawn("worker" .. i, worker, i) end
sched:spawn("producer", producer)
sched:spawn("saboteur", function() sleep(10); error("oops") end)
sched:spawn("ticker", function()
  for _ = 1, 50 do coroutine.yield("yield") end
end)
sched:run()

local names = {}
for k in pairs(stats) do names[#names + 1] = k end
table.sort(names)
for i, k in ipairs(names) do
  names[i] = string.format("%s %d/%d (%d tries)", k, stats[k].done, stats[k].failed, stats[k].tries)
end
print(table.concat(names, ", "))
print(string.format("switches %d time %d live %d crashed %s hash %d", sched.switches, sched.now, sched.live, table.concat(sched.crashed, ","), hash))
