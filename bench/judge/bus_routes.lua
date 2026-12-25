--@ other small=39
-- Journey planner over a town's bus network: builds lines and stops, answers
-- earliest-arrival queries with a priority queue and describes the trips.

local QUERIES = tonumber(arg and arg[1]) or 2000

local seed = 60607
local function rand(n)
  seed = (seed * 48271) % 2147483647
  return seed % n + 1
end

local Heap = {}
Heap.__index = Heap
function Heap.new(less) return setmetatable({ n = 0, less = less }, Heap) end
function Heap:push(v)
  self.n = self.n + 1
  local i = self.n
  while i > 1 do
    local p = math.floor(i / 2)
    if not self.less(v, self[p]) then break end
    self[i] = self[p]
    i = p
  end
  self[i] = v
end
function Heap:pop()
  if self.n == 0 then return nil end
  local top, last = self[1], self[self.n]
  self[self.n] = nil
  self.n = self.n - 1
  if self.n == 0 then return top end
  local i = 1
  while true do
    local c = 2 * i
    if c > self.n then break end
    if c < self.n and self.less(self[c + 1], self[c]) then c = c + 1 end
    if not self.less(self[c], last) then break end
    self[i] = self[c]
    i = c
  end
  self[i] = last
  return top
end

local Network = {}
Network.__index = Network

function Network.new() return setmetatable({ stops = {}, names = {}, lines = {} }, Network) end

function Network:stop(name)
  local s = self.stops[name]
  if not s then
    s = { name = name, rides = {}, walks = {} }
    self.stops[name] = s
    self.names[#self.names + 1] = name
  end
  return s
end

function Network:addLine(id, first, every, path)
  local line = { id = id, first = first, every = every, length = #path }
  self.lines[#self.lines + 1] = line
  local offset = 0
  for i = 1, #path - 1 do
    local from, to = self:stop(path[i].name), self:stop(path[i + 1].name)
    table.insert(from.rides, { line = line, to = to, offset = offset, minutes = path[i].minutes })
    offset = offset + path[i].minutes
  end
end

function Network:addWalk(a, b, minutes)
  a, b = self:stop(a), self:stop(b)
  table.insert(a.walks, { to = b, minutes = minutes })
  table.insert(b.walks, { to = a, minutes = minutes })
end

local function nextDeparture(ride, now)
  local base = ride.line.first + ride.offset
  if now <= base then return base end
  return base + math.ceil((now - base) / ride.line.every) * ride.line.every
end

function Network:plan(fromName, toName, start)
  local source, target = self.stops[fromName], self.stops[toName]
  if not source or not target then return nil, "no such stop" end
  local arrival, via, done = { [source] = start }, {}, {}
  local serial = 0
  local queue = Heap.new(function(a, b)
    if a.time ~= b.time then return a.time < b.time end
    return a.serial < b.serial
  end)
  local function reach(stop, time, step)
    if arrival[stop] and arrival[stop] <= time then return end
    arrival[stop], via[stop] = time, step
    serial = serial + 1
    queue:push({ stop = stop, time = time, serial = serial })
  end
  queue:push({ stop = source, time = start, serial = 0 })
  local settled = 0
  while true do
    local item = queue:pop()
    if not item then return nil, "unreachable" end
    local here = item.stop
    if here == target then break end
    if not done[here] then
      done[here] = true
      settled = settled + 1
      for _, r in ipairs(here.rides) do
        local leave = nextDeparture(r, item.time)
        reach(r.to, leave + r.minutes, { from = here, line = r.line.id, leave = leave })
      end
      for _, w in ipairs(here.walks) do
        reach(w.to, item.time + w.minutes, { from = here, line = "walk", leave = item.time })
      end
    end
  end
  local steps, at = {}, target
  while via[at] do
    table.insert(steps, 1, { line = via[at].line, from = via[at].from.name, to = at.name, leave = via[at].leave, arrive = arrival[at] })
    at = via[at].from
  end
  return { steps = steps, minutes = arrival[target] - start, settled = settled }
end

local function clock(t) return string.format("%02d:%02d", math.floor(t / 60) % 24, t % 60) end

local function describe(trip)
  local out, i = {}, 1
  while i <= #trip.steps do
    local s = trip.steps[i]
    local j = i
    while trip.steps[j + 1] and trip.steps[j + 1].line == s.line do j = j + 1 end
    out[#out + 1] = string.format("%s %s from %s to %s (%d stops)", clock(s.leave), s.line, s.from, trip.steps[j].to, j - i + 1)
    i = j + 1
  end
  return table.concat(out, "; "), #out
end

local town = Network.new()
local function stopName(x, y) return string.char(64 + x) .. y end
local SIZE = 14
for y = 1, SIZE do
  for _, way in ipairs({ 1, -1 }) do
    local row, column = {}, {}
    for k = 1, SIZE do
      local at = way == 1 and k or SIZE + 1 - k
      row[k] = { name = stopName(at, y), minutes = 1 + rand(4) }
      column[k] = { name = stopName(y, at), minutes = 1 + rand(4) }
    end
    if y % 2 == 1 then town:addLine("H" .. y .. (way == 1 and "e" or "w"), 300 + rand(20), 6 + rand(20), row) end
    if y % 3 ~= 0 then town:addLine("V" .. y .. (way == 1 and "s" or "n"), 300 + rand(20), 6 + rand(20), column) end
  end
end
for _ = 1, 120 do
  local x, y = rand(SIZE - 1), rand(SIZE - 1)
  town:addWalk(stopName(x, y), rand(2) == 1 and stopName(x + 1, y) or stopName(x, y + 1), 5 + rand(6))
end

local minutes, settled, changes, failed, check, worst = 0, 0, 0, 0, 0, nil
for q = 1, QUERIES do
  local from, to = town.names[rand(#town.names)], town.names[rand(#town.names)]
  if q % 50 == 0 then to = "Z99" end
  local trip, why = town:plan(from, to, 400 + rand(800))
  if trip then
    local text, legs = describe(trip)
    minutes, settled, changes = minutes + trip.minutes, settled + trip.settled, changes + legs
    check = (check * 37 + #text + trip.minutes) % 1000003
    if not worst or trip.minutes > worst.minutes then worst = { minutes = trip.minutes, text = text } end
  else
    failed = failed + #why
  end
end
print(string.format("%d stops, %d lines; slowest trip %d min:", #town.names, #town.lines, worst.minutes))
print("  " .. worst.text)
print(string.format("minutes %d settled %d legs %d failed %d check %d", minutes, settled, changes, failed, check))
