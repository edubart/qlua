--@ other small=1
-- Coroutines as generators, pipelines and cooperative tasks: a producer
-- generator feeds a chain of filter coroutines (map, filter, running sum,
-- batching) into a consumer, and a round-robin scheduler runs worker tasks
-- that pass messages through queues and yield when they have nothing to do.
-- Stresses: coroutine creation, resume/yield, wrap, closures.

local N = tonumber(arg and arg[1]) or 90

local wrap, yield = coroutine.wrap, coroutine.yield
local create, resume, status = coroutine.create, coroutine.resume, coroutine.status

---------------------------------------------------------------- pipelines

-- Generates the integers 1..n.
local function range(n)
  return wrap(function()
    for i = 1, n do
      yield(i)
    end
  end)
end

local function map(f, source)
  return wrap(function()
    for v in source do
      yield(f(v))
    end
  end)
end

local function filter(pred, source)
  return wrap(function()
    for v in source do
      if pred(v) then
        yield(v)
      end
    end
  end)
end

local function running_sum(source, modulus)
  return wrap(function()
    local acc = 0
    for v in source do
      acc = (acc + v) % modulus
      yield(acc)
    end
  end)
end

-- Groups consecutive values into arrays of k elements.
local function batch(k, source)
  return wrap(function()
    local group = {}
    for v in source do
      group[#group + 1] = v
      if #group == k then
        yield(group)
        group = {}
      end
    end
    if #group > 0 then
      yield(group)
    end
  end)
end

local function pipeline(n)
  local source = range(n)
  local squares = map(function(x) return x * x % 1000003 end, source)
  local odd = filter(function(x) return x % 2 == 1 end, squares)
  local sums = running_sum(odd, 1000000007)
  local total, groups = 0, 0
  for group in batch(16, sums) do
    groups = groups + 1
    for i = 1, #group do
      total = (total + group[i] * i) % 1000000007
    end
  end
  return total, groups
end

-- The same computation with plain loops, to check the pipeline.
local function pipeline_direct(n)
  local acc, total, groups, pos = 0, 0, 0, 0
  for x = 1, n do
    local sq = x * x % 1000003
    if sq % 2 == 1 then
      acc = (acc + sq) % 1000000007
      pos = pos + 1
      total = (total + acc * pos) % 1000000007
      if pos == 16 then
        groups = groups + 1
        pos = 0
      end
    end
  end
  if pos > 0 then
    groups = groups + 1
  end
  return total, groups
end

---------------------------------------------------------------- scheduler

local Queue = {}
Queue.__index = Queue

function Queue.new()
  return setmetatable({ first = 1, last = 0, items = {} }, Queue)
end

function Queue:push(v)
  self.last = self.last + 1
  self.items[self.last] = v
end

function Queue:pop()
  if self.first > self.last then
    return nil
  end
  local v = self.items[self.first]
  self.items[self.first] = nil
  self.first = self.first + 1
  return v
end

function Queue:is_empty()
  return self.first > self.last
end

-- Runs tasks round-robin until all of them have finished.
local function run_scheduler(tasks)
  local ready = Queue.new()
  for i = 1, #tasks do
    ready:push(create(tasks[i]))
  end
  local switches = 0
  while not ready:is_empty() do
    local co = ready:pop()
    local ok, err = resume(co)
    if not ok then
      error(err)
    end
    switches = switches + 1
    if status(co) ~= "dead" then
      ready:push(co)
    end
  end
  return switches
end

-- A ring of workers: each one takes messages from its inbox, transforms them
-- and passes them to the next worker until their hop count runs out.
local function ring(workers, messages, hops)
  local inboxes = {}
  for i = 1, workers do
    inboxes[i] = Queue.new()
  end
  for m = 1, messages do
    inboxes[(m - 1) % workers + 1]:push({ id = m, value = m, hops = hops })
  end
  local delivered, checksum = 0, 0
  local tasks = {}
  for i = 1, workers do
    local inbox = inboxes[i]
    local outbox = inboxes[i % workers + 1]
    tasks[i] = function()
      while delivered < messages do
        local msg = inbox:pop()
        if msg then
          msg.value = (msg.value * 31 + i) % 65521
          msg.hops = msg.hops - 1
          if msg.hops == 0 then
            delivered = delivered + 1
            checksum = (checksum + msg.value * msg.id) % 1000000007
          else
            outbox:push(msg)
          end
        else
          yield()
        end
      end
    end
  end
  local switches = run_scheduler(tasks)
  return checksum, switches
end

---------------------------------------------------------------- main

local expected_total, expected_groups = pipeline_direct(20000)
local checksum = 0
for round = 1, N do
  local total, groups = pipeline(20000)
  if total ~= expected_total or groups ~= expected_groups then
    error("pipeline result differs from the direct computation")
  end
  local ring_sum, switches = ring(8, 50, 400)
  checksum = (checksum + total + groups * round + ring_sum + switches) % 1000000007
end
print(string.format("coroutines %d", checksum))
