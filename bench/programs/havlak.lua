--@ other small=1
-- Havlak's loop recognition algorithm (as in Hundt, "Loop Recognition in
-- C++/Java/Go/Scala", 2011) run on generated control-flow graphs. Builds a
-- loop structure graph (loop nesting forest) with union-find and DFS numbers.
-- Stresses: many small objects, tables used as sets and maps keyed by
-- objects, recursion, list manipulation.

local N = tonumber(arg and arg[1]) or 48

---------------------------------------------------------------- CFG

local BasicBlock = {}
BasicBlock.__index = BasicBlock

function BasicBlock.new(name)
  return setmetatable({ name = name, in_edges = {}, out_edges = {} }, BasicBlock)
end

function BasicBlock:add_out_edge(to)
  self.out_edges[#self.out_edges + 1] = to
end

function BasicBlock:add_in_edge(from)
  self.in_edges[#self.in_edges + 1] = from
end

local CFG = {}
CFG.__index = CFG

function CFG.new()
  return setmetatable({ blocks = {}, num_nodes = 0, start_node = nil, edges = {} }, CFG)
end

function CFG:create_node(name)
  local node = self.blocks[name]
  if not node then
    node = BasicBlock.new(name)
    self.blocks[name] = node
    self.num_nodes = self.num_nodes + 1
  end
  if self.num_nodes == 1 then
    self.start_node = node
  end
  return node
end

function CFG:add_edge(from_name, to_name)
  local from = self:create_node(from_name)
  local to = self:create_node(to_name)
  from:add_out_edge(to)
  to:add_in_edge(from)
  self.edges[#self.edges + 1] = { from = from, to = to }
end

---------------------------------------------------------------- loops

local SimpleLoop = {}
SimpleLoop.__index = SimpleLoop

function SimpleLoop.new(header, is_reducible)
  local loop = setmetatable({
    blocks = {},
    children = {},
    parent = nil,
    header = header,
    is_root = false,
    is_reducible = is_reducible,
    counter = 0,
    nesting_level = 0,
    depth_level = 0,
  }, SimpleLoop)
  if header then
    loop.blocks[#loop.blocks + 1] = header
  end
  return loop
end

function SimpleLoop:add_node(bb)
  self.blocks[#self.blocks + 1] = bb
end

function SimpleLoop:add_child_loop(loop)
  self.children[#self.children + 1] = loop
end

function SimpleLoop:set_parent(parent)
  self.parent = parent
  parent:add_child_loop(self)
end

function SimpleLoop:set_nesting_level(level)
  self.nesting_level = level
  if level == 0 then
    self.is_root = true
  end
end

local LoopStructureGraph = {}
LoopStructureGraph.__index = LoopStructureGraph

function LoopStructureGraph.new()
  local root = SimpleLoop.new(nil, true)
  root:set_nesting_level(0)
  return setmetatable({ root = root, loops = { root }, loop_counter = 1 }, LoopStructureGraph)
end

function LoopStructureGraph:create_new_loop(header, is_reducible)
  local loop = SimpleLoop.new(header, is_reducible)
  loop.counter = self.loop_counter
  self.loop_counter = self.loop_counter + 1
  self.loops[#self.loops + 1] = loop
  return loop
end

local function calculate_nesting_level_rec(loop, depth)
  loop.depth_level = depth
  for _, child in ipairs(loop.children) do
    calculate_nesting_level_rec(child, depth + 1)
    loop:set_nesting_level(math.max(loop.nesting_level, 1 + child.nesting_level))
  end
end

function LoopStructureGraph:calculate_nesting_level()
  for _, loop in ipairs(self.loops) do
    if not loop.is_root and not loop.parent then
      loop:set_parent(self.root)
    end
  end
  calculate_nesting_level_rec(self.root, 0)
end

function LoopStructureGraph:num_loops()
  return #self.loops
end

---------------------------------------------------------------- union-find

local UnionFindNode = {}
UnionFindNode.__index = UnionFindNode

function UnionFindNode.new()
  return setmetatable({ parent = nil, bb = nil, dfs_number = 0, loop = nil }, UnionFindNode)
end

function UnionFindNode:init(bb, dfs_number)
  self.parent = self
  self.bb = bb
  self.dfs_number = dfs_number
  self.loop = nil
end

-- Finds the set representative, compressing the path walked.
function UnionFindNode:find_set()
  local path = {}
  local node = self
  while node ~= node.parent do
    if node.parent ~= node.parent.parent then
      path[#path + 1] = node
    end
    node = node.parent
  end
  for i = 1, #path do
    path[i].parent = node.parent
  end
  return node
end

function UnionFindNode:union(other)
  self.parent = other
end

---------------------------------------------------------------- Havlak

local UNVISITED = -1
local BB_NONHEADER, BB_REDUCIBLE, BB_SELF, BB_IRREDUCIBLE, BB_DEAD = 1, 2, 3, 4, 5
local MAX_NON_BACK_PREDS = 32 * 1024

local function find_loops(cfg, lsg)
  local start = cfg.start_node
  if not start then return 0 end
  local size = cfg.num_nodes

  local non_back_preds = {} -- [w] = ordered set of dfs numbers
  local back_preds = {}     -- [w] = list of dfs numbers
  local number = {}         -- [bb] = dfs number
  local header = {}
  local types = {}
  local last = {}
  local nodes = {}

  for i = 0, size - 1 do
    non_back_preds[i] = { list = {}, has = {} }
    back_preds[i] = {}
    nodes[i] = UnionFindNode.new()
  end

  local function is_ancestor(w, v)
    return w <= v and v <= last[w]
  end

  local function dfs(current_node, current)
    nodes[current]:init(current_node, current)
    number[current_node] = current
    local last_id = current
    for _, target in ipairs(current_node.out_edges) do
      if number[target] == UNVISITED then
        last_id = dfs(target, last_id + 1)
      end
    end
    last[current] = last_id
    return last_id
  end

  for _, bb in pairs(cfg.blocks) do
    number[bb] = UNVISITED
  end
  dfs(start, 0)

  -- Classify every incoming edge as a back edge or not.
  for w = 0, size - 1 do
    header[w] = 0
    types[w] = BB_NONHEADER
    local node_w = nodes[w].bb
    if not node_w then
      types[w] = BB_DEAD
    else
      for _, node_v in ipairs(node_w.in_edges) do
        local v = number[node_v]
        if v ~= UNVISITED then
          if is_ancestor(w, v) then
            local bp = back_preds[w]
            bp[#bp + 1] = v
          else
            local set = non_back_preds[w]
            if not set.has[v] then
              set.has[v] = true
              set.list[#set.list + 1] = v
            end
          end
        end
      end
    end
  end
  header[0] = 0

  -- Visit nodes bottom-up in DFS order, collapsing each loop body into its
  -- header.
  for w = size - 1, 0, -1 do
    local node_pool, in_pool = {}, {}
    local node_w = nodes[w].bb
    if node_w then
      for _, v in ipairs(back_preds[w]) do
        if v ~= w then
          local rep = nodes[v]:find_set()
          if not in_pool[rep] then
            in_pool[rep] = true
            node_pool[#node_pool + 1] = rep
          end
        else
          types[w] = BB_SELF
        end
      end

      local work_list = {}
      for i = 1, #node_pool do work_list[i] = node_pool[i] end
      if #node_pool > 0 then
        types[w] = BB_REDUCIBLE
      end

      local head = 1
      while head <= #work_list do
        local x = work_list[head]
        head = head + 1
        local preds = non_back_preds[x.dfs_number]
        if #preds.list > MAX_NON_BACK_PREDS then
          return 0
        end
        for _, iter in ipairs(preds.list) do
          local ydash = nodes[iter]:find_set()
          local d = ydash.dfs_number
          if not is_ancestor(w, d) then
            types[w] = BB_IRREDUCIBLE
            local set = non_back_preds[w]
            if not set.has[d] then
              set.has[d] = true
              set.list[#set.list + 1] = d
            end
          elseif d ~= w and not in_pool[ydash] then
            in_pool[ydash] = true
            work_list[#work_list + 1] = ydash
            node_pool[#node_pool + 1] = ydash
          end
        end
      end

      if #node_pool > 0 or types[w] == BB_SELF then
        local loop = lsg:create_new_loop(node_w, types[w] ~= BB_IRREDUCIBLE)
        nodes[w].loop = loop
        for _, node in ipairs(node_pool) do
          header[node.dfs_number] = w
          node:union(nodes[w])
          if node.loop then
            node.loop:set_parent(loop)
          else
            loop:add_node(node.bb)
          end
        end
      end
    end
  end
  return lsg:num_loops()
end

---------------------------------------------------------------- graph builders

local function build_connect(cfg, from, to)
  cfg:add_edge(from, to)
end

local function build_straight(cfg, start, n)
  for i = 0, n - 1 do
    build_connect(cfg, start + i, start + i + 1)
  end
  return start + n
end

local function build_diamond(cfg, start)
  cfg:add_edge(start, start + 1)
  cfg:add_edge(start, start + 2)
  cfg:add_edge(start + 1, start + 3)
  cfg:add_edge(start + 2, start + 3)
  return start + 3
end

-- Three nested loops: an outer loop around two diamonds, each with a back
-- edge.
local function build_base_loop(cfg, from)
  local header = build_straight(cfg, from, 1)
  local diamond1 = build_diamond(cfg, header)
  local d11 = build_straight(cfg, diamond1, 1)
  local diamond2 = build_diamond(cfg, d11)
  local footer = build_straight(cfg, diamond2, 1)
  build_connect(cfg, diamond2, d11)
  build_connect(cfg, diamond1, header)
  build_connect(cfg, footer, from)
  return build_straight(cfg, footer, 1)
end

-- The benchmark graph: a base loop at the entry, then `trees` subgraphs,
-- each a sequence of `chains` loops containing `per_chain` base loops.
local function build_big_cfg(trees, chains, per_chain)
  local cfg = CFG.new()
  cfg:create_node(0)
  build_base_loop(cfg, 0)
  cfg:create_node(1)
  build_connect(cfg, 0, 2)
  local n = 2
  for _ = 1, trees do
    cfg:create_node(n + 1)
    build_connect(cfg, 2, n + 1)
    n = n + 1
    for _ = 1, chains do
      local top = n
      n = build_straight(cfg, n, 1)
      for _ = 1, per_chain do
        n = build_base_loop(cfg, n)
      end
      local bottom = build_straight(cfg, n, 1)
      build_connect(cfg, n, top)
      n = bottom
    end
    build_connect(cfg, n, 1)
  end
  return cfg
end

---------------------------------------------------------------- main

local checksum = 0

-- Many runs over a small graph (mostly allocation and setup).
local simple = CFG.new()
simple:create_node(0)
build_base_loop(simple, 0)
simple:create_node(1)
build_connect(simple, 0, 2)
for _ = 1, 200 * N do
  local found = find_loops(simple, LoopStructureGraph.new())
  if found ~= 4 then
    error("wrong loop count on the simple graph: " .. found)
  end
  checksum = checksum + found
end

-- A few runs over a large graph.
local trees, chains, per_chain = 2, 10, N < 5 and 5 or 25
local big = build_big_cfg(trees, chains, per_chain)
for _ = 1, N do
  local lsg = LoopStructureGraph.new()
  local found = find_loops(big, lsg)
  -- every base loop holds 3 loops, plus one loop per chain, plus 2 (the
  -- artificial root and the entry loop); with 10, 100, 25 this is Hundt's
  -- published 76002
  local expected = 3 * trees * chains * per_chain + trees * chains + 2
  if found ~= expected then
    error(string.format("wrong loop count: %d, expected %d", found, expected))
  end
  lsg:calculate_nesting_level()
  local depth_sum, max_nesting, blocks = 0, 0, 0
  for _, loop in ipairs(lsg.loops) do
    depth_sum = depth_sum + loop.depth_level
    blocks = blocks + #loop.blocks
    if loop.nesting_level > max_nesting then
      max_nesting = loop.nesting_level
    end
  end
  checksum = checksum + found + depth_sum + max_nesting * 1000 + blocks
end

print(string.format("havlak %d", checksum))
