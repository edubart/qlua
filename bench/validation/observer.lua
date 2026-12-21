-- An event/observer system: objects subscribe callbacks (closures capturing
-- their state) to named events, events are emitted with varargs, handlers
-- may unsubscribe themselves or others during dispatch, "once" handlers,
-- per-object private data in weak-keyed registries, objects created and
-- destroyed continually, with periodic collectgarbage('step') calls.

local N = tonumber(arg and arg[1]) or 60000   -- number of simulation steps

local format, select = string.format, select

local seed = 2718281
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

---------------------------------------------------------------- event bus

local Bus = {}
Bus.__index = Bus

function Bus.new()
  return setmetatable({ handlers = {}, depth = 0, dirty = {}, emitted = 0, calls = 0 }, Bus)
end

-- returns a subscription token; token:cancel() unsubscribes
function Bus:on(event, fn, owner, once)
  local list = self.handlers[event]
  if not list then
    list = {}
    self.handlers[event] = list
  end
  local sub = { fn = fn, owner = owner, once = once, active = true, event = event, bus = self }
  list[#list + 1] = sub
  return sub
end

local function cancel(sub)
  if sub.active then
    sub.active = false
    sub.bus.dirty[sub.event] = true
    if sub.bus.depth == 0 then sub.bus:compact() end
  end
end

function Bus:compact()
  for event in pairs(self.dirty) do
    local list = self.handlers[event]
    local j = 0
    for i = 1, #list do
      local s = list[i]
      if s.active then
        j = j + 1
        list[j] = s
      end
    end
    for i = #list, j + 1, -1 do list[i] = nil end
    if j == 0 then self.handlers[event] = nil end
  end
  self.dirty = {}
end

function Bus:emit(event, ...)
  local list = self.handlers[event]
  self.emitted = self.emitted + 1
  if not list then return 0 end
  self.depth = self.depth + 1
  local n, delivered = #list, 0   -- handlers added during dispatch wait for the next emit
  for i = 1, n do
    local s = list[i]
    if s.active then
      if s.once then cancel(s) end
      s.fn(...)
      delivered = delivered + 1
    end
  end
  self.calls = self.calls + delivered
  self.depth = self.depth - 1
  if self.depth == 0 and next(self.dirty) then self:compact() end
  return delivered
end

---------------------------------------------------------------- objects

-- private per-object data, keyed weakly so that destroyed objects vanish
local private = setmetatable({}, { __mode = "k" })
local subscriptions = setmetatable({}, { __mode = "k" })

local function track(obj, sub)
  local list = subscriptions[obj]
  if not list then
    list = {}
    subscriptions[obj] = list
  end
  list[#list + 1] = sub
  return sub
end

local function destroy(obj)
  local list = subscriptions[obj]
  if list then
    for i = 1, #list do cancel(list[i]) end
    subscriptions[obj] = nil
  end
  obj.dead = true
end

local bus = Bus.new()

local function new_sensor(id)
  local obj = { kind = "sensor", id = id }
  private[obj] = { readings = 0, last = 0 }
  return obj
end

local function new_averager(id, sensor_id)
  local obj = { kind = "averager", id = id }
  local sum, count = 0, 0
  private[obj] = { window = {} }
  track(obj, bus:on("reading", function(sid, value, ts)
    if sid == sensor_id then
      sum = sum + value
      count = count + 1
      local w = private[obj].window
      w[#w + 1] = value
      if #w > 16 then table.remove(w, 1) end
      if count % 10 == 0 then
        bus:emit("average", obj.id, math.floor(sum / count), ts)
      end
    end
  end, obj))
  obj.stats = function() return sum, count end
  return obj
end

local function new_alarm(id, threshold, max_triggers)
  local obj = { kind = "alarm", id = id, triggered = 0 }
  private[obj] = { threshold = threshold }
  local sub
  sub = track(obj, bus:on("average", function(src, avg, ts)
    if avg > private[obj].threshold then
      obj.triggered = obj.triggered + 1
      bus:emit("alert", obj.id, src, avg)
      if obj.triggered >= max_triggers then
        cancel(sub)   -- unsubscribe itself in the middle of a dispatch
      end
    end
  end, obj))
  return obj
end

local function new_logger(id)
  local obj = { kind = "logger", id = id, lines = 0, digest = 0 }
  private[obj] = { created = id }
  local function log(...)
    local n = select("#", ...)
    local args = { ... }
    local d = obj.digest
    for i = 1, n do
      local v = args[i]
      if type(v) == "number" then d = (d * 31 + v) % 1000003 end
    end
    obj.digest = d
    obj.lines = obj.lines + 1
  end
  track(obj, bus:on("alert", log, obj))
  track(obj, bus:on("lifecycle", log, obj))
  return obj
end

---------------------------------------------------------------- simulation

local sensors, averagers, alarms, loggers = {}, {}, {}, {}
local next_id = 1
local function new_id()
  local id = next_id
  next_id = next_id + 1
  return id
end

for i = 1, 40 do sensors[i] = new_sensor(new_id()) end
for i = 1, 3 do loggers[i] = new_logger(new_id()) end
for i = 1, 60 do
  averagers[i] = new_averager(new_id(), sensors[rand(#sensors) + 1].id)
end
for i = 1, 20 do alarms[i] = new_alarm(new_id(), 400 + rand(400), 1 + rand(5)) end

local created, destroyed, once_fired = 0, 0, 0
for step = 1, N do
  -- every step, a few sensors report
  for _ = 1, 3 do
    local s = sensors[rand(#sensors) + 1]
    local p = private[s]
    local value = (p.last + rand(200) - 90) % 1000
    p.last = value
    p.readings = p.readings + 1
    bus:emit("reading", s.id, value, step)
  end
  -- churn: replace an averager or an alarm now and then
  if step % 25 == 0 then
    local k = rand(#averagers) + 1
    destroy(averagers[k])
    bus:emit("lifecycle", averagers[k].id, -1)
    averagers[k] = new_averager(new_id(), sensors[rand(#sensors) + 1].id)
    bus:emit("lifecycle", averagers[k].id, 1)
    created, destroyed = created + 1, destroyed + 1
  end
  if step % 40 == 0 then
    local k = rand(#alarms) + 1
    destroy(alarms[k])
    alarms[k] = new_alarm(new_id(), 400 + rand(400), 1 + rand(5))
    created, destroyed = created + 1, destroyed + 1
  end
  -- one-shot watchers
  if step % 100 == 0 then
    bus:on("alert", function(alarm_id, src, avg) once_fired = once_fired + 1 end, nil, true)
  end
  if step % 1000 == 0 then
    collectgarbage("step")
  end
end

-- everything still alive must still have its private data
collectgarbage("collect")
local live, with_private = 0, 0
for _, group in ipairs({ sensors, averagers, alarms, loggers }) do
  for _, obj in ipairs(group) do
    live = live + 1
    if private[obj] then with_private = with_private + 1 end
  end
end
assert(live == with_private, "weak registry lost a live object")

local handler_count = 0
for event, list in pairs(bus.handlers) do
  for _, s in ipairs(list) do
    assert(s.active, "inactive handler left after compaction")
    handler_count = handler_count + 1
  end
end

local triggered, logged, digest = 0, 0, 0
for _, a in ipairs(alarms) do triggered = triggered + a.triggered end
for _, l in ipairs(loggers) do
  logged = logged + l.lines
  digest = (digest * 7 + l.digest) % 1000000007
end
local readings, avgsum = 0, 0
for _, s in ipairs(sensors) do readings = readings + private[s].readings end
for _, a in ipairs(averagers) do
  local sum, count = a.stats()
  if count > 0 then avgsum = avgsum + math.floor(sum / count) end
end

print(format("observer steps=%d emitted=%d calls=%d handlers=%d created=%d destroyed=%d readings=%d avgsum=%d triggered=%d logged=%d once=%d digest=%d",
  N, bus.emitted, bus.calls, handler_count, created, destroyed, readings, avgsum,
  triggered, logged, once_fired, digest))
