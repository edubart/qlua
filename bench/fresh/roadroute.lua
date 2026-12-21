-- Route planning on a road network: Dijkstra distance tables and A* point to
-- point searches over adjacency lists, with a binary heap as the open set.

local function heapPush(heap, cost, node)
  local i = #heap + 1
  local item = { cost = cost, node = node }
  while i > 1 do
    local parent = math.floor(i / 2)
    if heap[parent].cost <= cost then break end
    heap[i] = heap[parent]
    i = parent
  end
  heap[i] = item
end

local function heapPop(heap)
  local top, n = heap[1], #heap
  local item = heap[n]
  heap[n] = nil
  n = n - 1
  if n > 0 then
    local i = 1
    while true do
      local child = i * 2
      if child > n then break end
      if child < n and heap[child + 1].cost < heap[child].cost then child = child + 1 end
      if heap[child].cost >= item.cost then break end
      heap[i] = heap[child]
      i = child
    end
    heap[i] = item
  end
  return top.node, top.cost
end

local seed = 777
local function random(n)
  seed = seed * 16807 % 2147483647
  return seed % n + 1
end

---------------------------------------------------------------- the network
local function connect(a, b, minutes, kind)
  a.roads[#a.roads + 1] = { to = b, minutes = minutes, kind = kind }
  b.roads[#b.roads + 1] = { to = a, minutes = minutes, kind = kind }
end

-- Towns on a jittered grid; some streets are missing, a few are highways
local function buildNetwork(width, height)
  local towns = {}
  local function at(x, y) return towns[(y - 1) * width + x] end
  for y = 1, height do
    for x = 1, width do
      towns[#towns + 1] = {
        id = #towns + 1, roads = {},
        x = x * 10 + random(6), y = y * 10 + random(6),
      }
    end
  end
  local function join(a, b, kind)
    local dx, dy = a.x - b.x, a.y - b.y
    local speed = kind == "highway" and 2 or 1
    connect(a, b, math.floor(math.sqrt(dx * dx + dy * dy) * (100 + random(40)) / speed), kind)
  end
  for y = 1, height do
    for x = 1, width do
      local town = at(x, y)
      if x < width and random(10) > 1 then join(town, at(x + 1, y), "street") end
      if y < height and random(10) > 1 then join(town, at(x, y + 1), "street") end
      if x + 5 <= width and x % 5 == 0 and y % 5 == 0 then join(town, at(x + 5, y), "highway") end
    end
  end
  return towns
end

------------------------------------------------------------------ searches
local function distancesFrom(source)
  local dist, done, heap = { [source] = 0 }, {}, {}
  heapPush(heap, 0, source)
  while #heap > 0 do
    local town, cost = heapPop(heap)
    if not done[town] then
      done[town] = true
      for _, road in ipairs(town.roads) do
        local new = cost + road.minutes
        local old = dist[road.to]
        if not old or new < old then
          dist[road.to] = new
          heapPush(heap, new, road.to)
        end
      end
    end
  end
  return dist
end

local function findRoute(from, to, avoid)
  local function estimate(town)
    local dx, dy = town.x - to.x, town.y - to.y
    return math.sqrt(dx * dx + dy * dy) * 50     -- never above the true cost
  end
  local best, cameFrom, closed, heap = { [from] = 0 }, {}, {}, {}
  local expanded = 0
  heapPush(heap, estimate(from), from)
  while #heap > 0 do
    local town = heapPop(heap)
    if town == to then
      local route = {}
      while town do
        table.insert(route, 1, town)
        town = cameFrom[town]
      end
      return route, best[to], expanded
    end
    if not closed[town] then
      closed[town] = true
      expanded = expanded + 1
      for _, road in ipairs(town.roads) do
        if road.kind ~= avoid then
          local cost = best[town] + road.minutes
          if cost < (best[road.to] or math.huge) then
            best[road.to] = cost
            cameFrom[road.to] = town
            heapPush(heap, cost + estimate(road.to), road.to)
          end
        end
      end
    end
  end
  return nil, math.huge, expanded
end

local N = tonumber(arg and arg[1]) or 125
local towns = buildNetwork(40, 40)
local reach, total, hops, work, detour = 0, 0, 0, 0, 0
for _ = 1, N do
  local from, to = towns[random(#towns)], towns[random(#towns)]
  local route, cost, expanded = findRoute(from, to)
  work = work + expanded
  if route then
    total, hops = total + cost, hops + #route
    local _, slow, more = findRoute(from, to, "highway")
    if slow < math.huge then detour = detour + slow - cost end
    work = work + more
  end
  local dist = distancesFrom(from)
  assert((dist[to] or math.huge) == cost)
  for _, town in ipairs(towns) do
    if dist[town] and dist[town] <= 12000 then reach = reach + 1 end
  end
end
print(string.format("roadroute minutes=%d hops=%d expanded=%d detour=%d reach=%d", total, hops, work, detour, reach))
