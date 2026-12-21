-- A* path finding on a generated 2-D grid map with obstacles and terrain
-- costs: open list as a binary heap, came-from and cost maps keyed by
-- integer cell ids, path reconstruction. Answers several queries and
-- cross-checks every A* cost against Dijkstra (A* with a zero heuristic).

local N = tonumber(arg and arg[1]) or 42  -- number of queries

local format, abs = string.format, math.abs
local floor = math.floor

local W, H = 160, 120

local seed = 8675309
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

---------------------------------------------------------------- map

-- cost 0 = wall, otherwise the cost of entering the cell
local map = {}
for y = 0, H - 1 do
  for x = 0, W - 1 do
    local r = rand(100)
    local cost = 1
    if r < 15 then cost = 0 elseif r < 25 then cost = 3 elseif r < 30 then cost = 7 end
    map[y * W + x + 1] = cost
  end
end
-- a few long walls with gaps, like rooms
for k = 1, 6 do
  local x0 = k * 22 + rand(8)
  local gap = rand(H)
  for y = 0, H - 1 do
    if abs(y - gap) > 4 then map[y * W + x0 + 1] = 0 end
  end
end

local function cell(x, y) return y * W + x + 1 end
local function coords(id)
  local i = id - 1
  return i % W, floor(i / W)
end

---------------------------------------------------------------- heap

local Heap = {}
Heap.__index = Heap

function Heap.new() return setmetatable({ n = 0, items = {}, prio = {} }, Heap) end

function Heap:push(item, p)
  local n = self.n + 1
  self.n = n
  local items, prio = self.items, self.prio
  -- sift up
  while n > 1 do
    local parent = floor(n / 2)
    if prio[parent] <= p then break end
    items[n], prio[n] = items[parent], prio[parent]
    n = parent
  end
  items[n], prio[n] = item, p
end

function Heap:pop()
  local n = self.n
  if n == 0 then return nil end
  local items, prio = self.items, self.prio
  local top, top_p = items[1], prio[1]
  local last, last_p = items[n], prio[n]
  items[n], prio[n] = nil, nil
  n = n - 1
  self.n = n
  if n > 0 then
    local i = 1
    while true do
      local c = i * 2
      if c > n then break end
      if c < n and prio[c + 1] < prio[c] then c = c + 1 end
      if last_p <= prio[c] then break end
      items[i], prio[i] = items[c], prio[c]
      i = c
    end
    items[i], prio[i] = last, last_p
  end
  return top, top_p
end

---------------------------------------------------------------- search

local dirs = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }

local function manhattan(ax, ay, bx, by)
  return abs(ax - bx) + abs(ay - by)
end

local function zero() return 0 end

-- returns path (list of cell ids from start to goal) and its cost,
-- or nil if unreachable; also the number of expanded nodes
local function astar(sx, sy, gx, gy, heuristic)
  local start, goal = cell(sx, sy), cell(gx, gy)
  local open = Heap.new()
  local g = { [start] = 0 }
  local came_from = {}
  local closed = {}
  open:push(start, heuristic(sx, sy, gx, gy))
  local expanded = 0
  while true do
    local current = open:pop()
    if not current then return nil, nil, expanded end
    if current == goal then break end
    if not closed[current] then
      closed[current] = true
      expanded = expanded + 1
      local cx, cy = coords(current)
      local gc = g[current]
      for i = 1, 4 do
        local d = dirs[i]
        local nx, ny = cx + d[1], cy + d[2]
        if nx >= 0 and nx < W and ny >= 0 and ny < H then
          local nid = cell(nx, ny)
          local c = map[nid]
          if c > 0 and not closed[nid] then
            local ng = gc + c
            local old = g[nid]
            if old == nil or ng < old then
              g[nid] = ng
              came_from[nid] = current
              open:push(nid, ng + heuristic(nx, ny, gx, gy))
            end
          end
        end
      end
    end
  end
  -- reconstruct
  local path = {}
  local node = goal
  while node do
    path[#path + 1] = node
    node = came_from[node]
  end
  -- reverse in place
  local n = #path
  for i = 1, floor(n / 2) do
    path[i], path[n - i + 1] = path[n - i + 1], path[i]
  end
  return path, g[goal], expanded
end

local function path_cost(path)
  local cost = 0
  for i = 2, #path do
    local ax, ay = coords(path[i - 1])
    local bx, by = coords(path[i])
    assert(abs(ax - bx) + abs(ay - by) == 1, "path is not contiguous")
    local c = map[path[i]]
    assert(c > 0, "path crosses a wall")
    cost = cost + c
  end
  return cost
end

local function random_open_cell()
  while true do
    local x, y = rand(W), rand(H)
    if map[cell(x, y)] > 0 then return x, y end
  end
end

---------------------------------------------------------------- main

local found, unreachable, total_cost, total_len = 0, 0, 0, 0
local exp_astar, exp_dijkstra = 0, 0
local checksum = 0
for q = 1, N do
  local sx, sy = random_open_cell()
  local gx, gy = random_open_cell()
  local path, cost, e1 = astar(sx, sy, gx, gy, manhattan)
  local path2, cost2, e2 = astar(sx, sy, gx, gy, zero)
  exp_astar = exp_astar + e1
  exp_dijkstra = exp_dijkstra + e2
  if path then
    assert(cost == cost2, "A* and Dijkstra disagree")
    assert(path_cost(path) == cost and path_cost(path2) == cost2, "path cost mismatch")
    assert(path[1] == cell(sx, sy) and path[#path] == cell(gx, gy))
    found = found + 1
    total_cost = total_cost + cost
    total_len = total_len + #path
    for i = 1, #path, 5 do checksum = (checksum * 7 + path[i]) % 1000000007 end
  else
    assert(path2 == nil, "reachability disagrees")
    unreachable = unreachable + 1
  end
end

print(format("pathfinding queries=%d found=%d unreachable=%d cost=%d length=%d expanded_astar=%d expanded_dijkstra=%d checksum=%d",
  N, found, unreachable, total_cost, total_len, exp_astar, exp_dijkstra, checksum))
