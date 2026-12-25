--@ other small=7
-- Journey planner for a tram network: lines, stops and timetables, best journeys with
-- few changes, closures of stops, and written directions for the traveller.

local QUERIES = tonumber(arg and arg[1]) or 420

local PriorityQueue = {}
PriorityQueue.__index = PriorityQueue
function PriorityQueue.new(less) return setmetatable({ n = 0, less = less }, PriorityQueue) end
function PriorityQueue:push(x)
  self.n = self.n + 1
  local i = self.n
  self[i] = x
  while i > 1 do
    local p = math.floor(i / 2)
    if not self.less(self[i], self[p]) then return end
    self[i], self[p] = self[p], self[i]
    i = p
  end
end
function PriorityQueue:pop()
  if self.n == 0 then return nil end
  local top = self[1]
  self[1], self[self.n] = self[self.n], nil
  self.n = self.n - 1
  local i = 1
  while true do
    local l, r, m = 2 * i, 2 * i + 1, i
    if l <= self.n and self.less(self[l], self[m]) then m = l end
    if r <= self.n and self.less(self[r], self[m]) then m = r end
    if m == i then return top end
    self[i], self[m] = self[m], self[i]
    i = m
  end
end

local seed = 31
local function random(n)
  seed = (seed * 48271) % 2147483647
  return seed % n + 1
end

local first = { "Mill", "Church", "Station", "Park", "Harbour", "King", "Bridge", "Market", "Garden", "School", "Tower", "Lake" }
local second = { "Street", "Square", "Lane", "Gate", "Hill", "End", "Road" }

local Network = {}
Network.__index = Network

function Network.new(width, height)
  local self = setmetatable({ stops = {}, lines = {}, width = width, height = height }, Network)
  for y = 0, height - 1 do
    for x = 0, width - 1 do
      local i = y * width + x
      local name = first[i % #first + 1] .. " " .. second[math.floor(i / #first) % #second + 1]
      if i >= #first * #second then name = "New " .. name end
      self.stops[i + 1] = { id = i + 1, name = name, x = x, y = y, lines = {}, closed = false }
    end
  end
  return self
end

function Network:stopAt(x, y) return self.stops[y * self.width + x + 1] end

-- a line wanders over the grid without visiting a stop twice
function Network:addLine(name, x, y, length)
  local line = { name = name, stops = {}, minutes = {}, every = 4 + random(4) * 2, offset = random(6), index = {} }
  local moves = { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }
  local heading = random(4)
  while #line.stops < length do
    local stop = self:stopAt(x, y)
    line.stops[#line.stops + 1] = stop
    line.index[stop.id] = #line.stops
    line.minutes[#line.stops] = 1 + random(3)
    stop.lines[#stop.lines + 1] = line
    local moved = false
    local turn = random(5) == 1 and random(4) or 0
    for k = 0, 3 do
      local m = moves[(heading + turn + k - 1) % 4 + 1]
      local nx, ny = x + m[1], y + m[2]
      if nx >= 0 and ny >= 0 and nx < self.width and ny < self.height
        and not line.index[self:stopAt(nx, ny).id] then
        x, y, heading, moved = nx, ny, (heading + turn + k - 1) % 4 + 1, true
        break
      end
    end
    if not moved then break end
  end
  self.lines[#self.lines + 1] = line
  return line
end

local function ride(line, from, to)
  local a, b = line.index[from.id], line.index[to.id]
  local t = 0
  for i = math.min(a, b), math.max(a, b) - 1 do t = t + line.minutes[i] end
  return t
end

local function nextDeparture(line, time)
  return time + (line.offset - time) % line.every
end

local CHANGE = 3
function Network:plan(from, to, start)
  if from.closed or to.closed then return nil, "stop is closed" end
  local queue = PriorityQueue.new(function(a, b)
    if a.cost ~= b.cost then return a.cost < b.cost end
    if a.time ~= b.time then return a.time < b.time end
    return a.stop.id < b.stop.id
  end)
  local done = {}
  queue:push { stop = from, time = start, cost = start, rides = 0 }
  while true do
    local state = queue:pop()
    if not state then return nil, "no connection" end
    if state.stop == to then return state end
    if not done[state.stop] then
      done[state.stop] = true
      for _, line in ipairs(state.stop.lines) do
        if line ~= state.line then
          local leave = nextDeparture(line, state.time + (state.line and 1 or 0))
          local here = line.index[state.stop.id]
          for dir = -1, 1, 2 do
            local t, i = leave, here + dir
            while line.stops[i] do
              t = t + line.minutes[dir == 1 and i - 1 or i]
              local stop = line.stops[i]
              if not stop.closed and not done[stop] then
                queue:push { stop = stop, time = t, cost = t + CHANGE * state.rides, rides = state.rides + 1,
                  line = line, from = state, leave = leave }
              end
              i = i + dir
            end
          end
        end
      end
    end
  end
end

local function clock(t) return string.format("%02d:%02d", math.floor(t / 60) % 24, t % 60) end

local function directions(state)
  local parts = {}
  local s = state
  while s.from do
    table.insert(parts, 1, string.format("%s line %s from %s to %s (%d min)", clock(s.leave), s.line.name,
      s.from.stop.name, s.stop.name, ride(s.line, s.from.stop, s.stop)))
    s = s.from
  end
  parts[#parts + 1] = "arrive " .. clock(state.time)
  return table.concat(parts, "; ")
end

local net = Network.new(14, 11)
for i = 1, 16 do
  net:addLine(i <= 9 and string.format("%d", i) or string.char(56 + i), random(14) - 1, random(11) - 1, 12 + random(18))
end

local found, failed, changes, sum, longest = 0, {}, 0, 0, nil
for q = 1, QUERIES do
  if q % 25 == 0 then
    local s = net.stops[random(#net.stops)]
    s.closed = not s.closed
  end
  local a, b = net.stops[random(#net.stops)], net.stops[random(#net.stops)]
  local journey, why = net:plan(a, b, 360 + random(900))
  if journey then
    found = found + 1
    changes = changes + math.max(0, journey.rides - 1)
    local text = directions(journey)
    if not longest or #text > #longest then longest = text end
    for i = 1, #text do sum = (sum * 31 + text:byte(i)) % 1000000007 end
  else
    failed[why] = (failed[why] or 0) + 1
  end
end
print("longest: " .. longest)
print(string.format("%d journeys, %d changes, %d without connection, %d to closed stops", found, changes,
  failed["no connection"] or 0, failed["stop is closed"] or 0))
print(string.format("checksum %d", sum))
