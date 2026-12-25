--@ other small=6
-- Maximum flow with Dinic's algorithm on a graph of node and edge objects: a
-- water network of random pipes in layers, then assigning people to tasks as a
-- matching. The flow is proved right by a cut of the same capacity.

local Graph = {}
Graph.__index = Graph

function Graph.new()
  return setmetatable({ nodes = {}, byName = {} }, Graph)
end

function Graph:node(name)
  local node = self.byName[name]
  if not node then
    node = { name = name, edges = {}, level = nil, cursor = 1 }
    self.byName[name] = node
    table.insert(self.nodes, node)
  end
  return node
end

function Graph:connect(from, to, capacity)
  local a, b = self:node(from), self:node(to)
  local forward = { from = a, to = b, capacity = capacity, flow = 0 }
  local backward = { from = b, to = a, capacity = 0, flow = 0, twin = forward }
  forward.twin = backward
  table.insert(a.edges, forward)
  table.insert(b.edges, backward)
  return forward
end

-- Breadth first; sets the level of every node that can still be reached.
function Graph:levels(source, sink)
  for _, node in ipairs(self.nodes) do
    node.level, node.cursor = nil, 1
  end
  source.level = 0
  local queue, first = { source }, 1
  while queue[first] do
    local node = queue[first]
    first = first + 1
    for _, edge in ipairs(node.edges) do
      if edge.flow < edge.capacity and not edge.to.level then
        edge.to.level = node.level + 1
        queue[#queue + 1] = edge.to
      end
    end
  end
  return sink.level ~= nil
end

local function push(node, sink, amount)
  if node == sink then return amount end
  while node.cursor <= #node.edges do
    local edge = node.edges[node.cursor]
    local spare = edge.capacity - edge.flow
    if spare > 0 and edge.to.level == node.level + 1 then
      local sent = push(edge.to, sink, math.min(amount, spare))
      if sent > 0 then
        edge.flow = edge.flow + sent
        edge.twin.flow = edge.twin.flow - sent
        return sent
      end
    end
    node.cursor = node.cursor + 1
  end
  return 0
end

function Graph:maxFlow(from, to)
  local source, sink = self:node(from), self:node(to)
  local total, phases = 0, 0
  while self:levels(source, sink) do
    phases = phases + 1
    repeat
      local sent = push(source, sink, math.huge)
      total = total + sent
    until sent == 0
  end
  self:verify(source, sink, total)
  return total, phases
end

function Graph:verify(source, sink, total)
  local cut = 0
  for _, node in ipairs(self.nodes) do
    local balance = 0
    for _, edge in ipairs(node.edges) do
      if edge.flow > edge.capacity or edge.flow ~= -edge.twin.flow then error("bad flow in a pipe") end
      balance = balance + edge.flow
      if node.level and not edge.to.level then cut = cut + edge.capacity end
    end
    local want = (node == source and total) or (node == sink and -total) or 0
    if balance ~= want then error("node " .. node.name .. " leaks") end
  end
  if cut ~= total then error("the flow is not maximal") end
end

local seed = 77
local function random(lo, hi)
  seed = seed * 48271 % 2147483647
  return lo + seed % (hi - lo + 1)
end

local function waterNetwork(layers, width)
  local g = Graph.new()
  local function name(layer, i) return "n" .. layer .. "/" .. i end
  for i = 1, width do
    g:connect("spring", name(1, i), random(20, 90))
    g:connect(name(layers, i), "town", random(20, 90))
  end
  for layer = 1, layers do
    for i = 1, width do
      if layer < layers then
        for _ = 1, 4 do
          g:connect(name(layer, i), name(layer + 1, random(1, width)), random(5, 40))
        end
      end
      local other = random(1, width)
      if other ~= i then g:connect(name(layer, i), name(layer, other), random(1, 25)) end
    end
  end
  return g
end

local function assignTasks(people, tasks)
  local g = Graph.new()
  local wishes = {}
  for t = 1, tasks do g:connect("task" .. t, "done", 1) end
  for p = 1, people do
    g:connect("start", "person" .. p, 1)
    for _ = 1, 3 do
      -- the tasks with low numbers are more popular
      local task = math.min(random(1, tasks), random(1, tasks))
      wishes[#wishes + 1] = g:connect("person" .. p, "task" .. task, 1)
    end
  end
  local assigned, phases = g:maxFlow("start", "done")
  local taken, count = {}, 0
  for _, wish in ipairs(wishes) do
    if wish.flow == 1 then
      if taken[wish.to] or taken[wish.from] then error("assigned twice") end
      taken[wish.to], taken[wish.from] = true, true
      count = count + 1
    end
  end
  if count ~= assigned then error("wrong number of assignments") end
  return assigned, phases
end

local n = tonumber(arg and arg[1]) or 48

local flows, rounds = 0, 0
for i = 1, 6 do
  local flow, phases = waterNetwork(n, n + i):maxFlow("spring", "town")
  flows, rounds = (flows * 1009 + flow) % 1000000007, rounds + phases
  if i == 1 then print(string.format("first network: flow %d in %d phases", flow, phases)) end
end
print(string.format("networks: hash %d, %d phases", flows, rounds))

local assigned, phases = assignTasks(n * 100, n * 95)
print(string.format("assigned %d of %d people in %d phases", assigned, n * 100, phases))
