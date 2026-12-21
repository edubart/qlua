-- Discrete-event simulation with coroutine-based processes: each process
-- is a coroutine that yields requests (wait for a time, take from a queue,
-- put into a queue) to a small event loop ordered by a binary heap. Models
-- a workshop: order generators, worker processes with bounded queues
-- between stages, flaky jobs run under pcall (yielding inside pcall), and
-- a supervisor that restarts crashed workers.

local N = tonumber(arg and arg[1]) or 55000  -- number of orders

local format, floor = string.format, math.floor
local yield, create, resume, status = coroutine.yield, coroutine.create, coroutine.resume, coroutine.status

local seed = 5551212
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

---------------------------------------------------------------- event loop

local sim = { now = 0, seq = 0, heap = {}, size = 0, procs = 0, resumes = 0, crashes = 0 }

local function heap_push(t, proc, value)
  sim.seq = sim.seq + 1
  local e = { t = t, seq = sim.seq, proc = proc, value = value }
  local h = sim.heap
  local i = sim.size + 1
  sim.size = i
  while i > 1 do
    local p = floor(i / 2)
    local pe = h[p]
    if pe.t < e.t or (pe.t == e.t and pe.seq < e.seq) then break end
    h[i] = pe
    i = p
  end
  h[i] = e
end

local function heap_pop()
  local h, n = sim.heap, sim.size
  if n == 0 then return nil end
  local top, last = h[1], h[n]
  h[n] = nil
  n = n - 1
  sim.size = n
  if n > 0 then
    local i = 1
    while true do
      local c = 2 * i
      if c > n then break end
      local ce = h[c]
      if c < n then
        local de = h[c + 1]
        if de.t < ce.t or (de.t == ce.t and de.seq < ce.seq) then c, ce = c + 1, de end
      end
      if last.t < ce.t or (last.t == ce.t and last.seq < ce.seq) then break end
      h[i] = ce
      i = c
    end
    h[i] = last
  end
  return top
end

local function schedule(proc, delay, value)
  heap_push(sim.now + delay, proc, value)
end

-- process API, called from inside coroutines
local function wait(t) return yield("wait", t) end

local Queue = {}
Queue.__index = Queue

local function new_queue(name, capacity)
  return setmetatable({ name = name, capacity = capacity, items = {}, first = 1, last = 0,
                        getters = {}, putters = {}, max_len = 0, puts = 0 }, Queue)
end

function Queue:len() return self.last - self.first + 1 end

local function q_push(q, item)
  q.last = q.last + 1
  q.items[q.last] = item
  q.puts = q.puts + 1
  if q:len() > q.max_len then q.max_len = q:len() end
end

local function q_pop(q)
  local item = q.items[q.first]
  q.items[q.first] = nil
  q.first = q.first + 1
  return item
end

local function get(q) return yield("get", q) end
local function put(q, item) return yield("put", q, item) end

-- handle one request yielded by a process
local function dispatch(proc, ok, req, a, b)
  if not ok then
    sim.crashes = sim.crashes + 1
    if proc.on_crash then proc.on_crash(req) end
    return
  end
  if status(proc.co) == "dead" then
    sim.procs = sim.procs - 1
    return
  end
  if req == "wait" then
    schedule(proc, a)
  elseif req == "get" then
    local q = a
    if q:len() > 0 then
      local item = q_pop(q)
      schedule(proc, 0, item)
      -- room freed: wake one blocked putter
      local p = table.remove(q.putters, 1)
      if p then
        q_push(q, p.item)
        schedule(p.proc, 0)
      end
    else
      q.getters[#q.getters + 1] = proc
    end
  elseif req == "put" then
    local q, item = a, b
    local g = table.remove(q.getters, 1)
    if g then
      q.puts = q.puts + 1
      schedule(g, 0, item)
      schedule(proc, 0)
    elseif q:len() < q.capacity then
      q_push(q, item)
      schedule(proc, 0)
    else
      q.putters[#q.putters + 1] = { proc = proc, item = item }
    end
  else
    error("unknown request " .. tostring(req))
  end
end

local function spawn(name, fn, ...)
  local proc = { name = name, co = create(fn) }
  sim.procs = sim.procs + 1
  local args = { ... }
  proc.start_args = args
  heap_push(sim.now, proc, nil)
  proc.started = false
  return proc
end

local unpack = table.unpack or unpack

local function run(until_time)
  while true do
    local e = heap_pop()
    if not e or e.t > until_time then break end
    sim.now = e.t
    local proc = e.proc
    sim.resumes = sim.resumes + 1
    if not proc.started then
      proc.started = true
      dispatch(proc, resume(proc.co, unpack(proc.start_args)))
    else
      dispatch(proc, resume(proc.co, e.value))
    end
  end
end

---------------------------------------------------------------- the model

local stats = { made = 0, cut = 0, assembled = 0, shipped = 0, failed_jobs = 0,
                retried = 0, scrapped = 0, restarts = 0, latency = 0, value = 0 }

local cut_q = new_queue("cut", 20)
local assemble_q = new_queue("assemble", 10)
local ship_q = new_queue("ship", 50)

local function generator(count)
  for i = 1, count do
    put(cut_q, { id = i, born = sim.now, size = 1 + rand(5), attempts = 0 })
    wait(1 + rand(4))
  end
end

local function cutter(id)
  while true do
    local order = get(cut_q)
    wait(2 + order.size)
    stats.cut = stats.cut + 1
    put(assemble_q, order)
  end
end

-- assembly is flaky: a job may raise an error, which the worker catches
-- with pcall (the job itself yields while waiting); after three failed
-- attempts the order is scrapped. Rarely the worker itself crashes.
local function assemble_job(order)
  wait(3 + order.size * 2)
  if rand(10) == 0 then
    error({ code = "jam", order = order.id })
  end
  wait(1)
  return order.size * 100 + rand(50)
end

local function assembler(id)
  while true do
    local order = get(assemble_q)
    local done = false
    while not done do
      order.attempts = order.attempts + 1
      local ok, result = pcall(assemble_job, order)
      if ok then
        order.value = result
        stats.assembled = stats.assembled + 1
        put(ship_q, order)
        done = true
      else
        assert(type(result) == "table" and result.code == "jam", "unexpected error")
        stats.failed_jobs = stats.failed_jobs + 1
        if order.attempts >= 3 then
          stats.scrapped = stats.scrapped + 1
          done = true
        else
          stats.retried = stats.retried + 1
          wait(5)   -- clear the jam
        end
      end
    end
    if rand(500) == 0 then
      error("assembler " .. id .. " broke down")   -- uncaught: crashes the process
    end
  end
end

local function shipper()
  while true do
    local batch = {}
    batch[1] = get(ship_q)
    -- collect whatever else is waiting, up to 8 per truck
    while #batch < 8 and ship_q:len() > 0 do batch[#batch + 1] = get(ship_q) end
    wait(10)
    for _, order in ipairs(batch) do
      stats.shipped = stats.shipped + 1
      stats.latency = stats.latency + (sim.now - order.born)
      stats.value = stats.value + order.value
    end
  end
end

local function start_assembler(id)
  local p = spawn("assembler" .. id, assembler, id)
  p.on_crash = function(err)
    -- supervisor: restart after a repair delay
    stats.restarts = stats.restarts + 1
    spawn("repair" .. id, function()
      wait(30)
      start_assembler(id)
    end)
  end
  return p
end

spawn("generator", generator, N)
for i = 1, 3 do spawn("cutter" .. i, cutter, i) end
for i = 1, 4 do start_assembler(i) end
spawn("shipper", shipper)

run(N * 1000)

-- conservation: every order is shipped or scrapped (a crash only happens
-- between orders, so none is lost and none may remain in the pipeline)
assert(stats.shipped + stats.scrapped == N,
  format("orders went missing: shipped %d scrapped %d of %d", stats.shipped, stats.scrapped, N))
assert(stats.assembled == stats.shipped, "assembled vs shipped")

print(format("queuesim orders=%d shipped=%d scrapped=%d failed_jobs=%d retried=%d restarts=%d resumes=%d crashes=%d end=%d latency=%d value=%d maxq=%d/%d/%d",
  N, stats.shipped, stats.scrapped, stats.failed_jobs, stats.retried, stats.restarts,
  sim.resumes, sim.crashes, sim.now, stats.latency, stats.value,
  cut_q.max_len, assemble_q.max_len, ship_q.max_len))
