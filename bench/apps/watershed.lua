--@ numeric small=36
-- Catchment areas from an elevation model: makes a landscape, fills its
-- pits (priority flood), finds where each cell drains, how much area flows
-- through it, the catchments with their rivers (Strahler order) and prints
-- the largest ones.
-- Usage: watershed.lua [cells per side]

local size = tonumber(arg and arg[1]) or 440

------------------------------------------------------------------ terrain

local Terrain = {}

function Terrain.random(seed)
  local state = seed
  return function()
    state = state * 48271 % 2147483647
    return state / 2147483647
  end
end

-- one layer of smooth noise with the given distance of its lattice points
function Terrain.add_noise(z, n, cell, height, rnd)
  local m = math.floor(n / cell) + 2
  local lattice = {}
  for i = 0, m do
    lattice[i] = {}
    for j = 0, m do lattice[i][j] = rnd() end
  end
  for y = 1, n do
    local gy = y / cell
    local iy = math.floor(gy)
    local fy = gy - iy
    fy = fy * fy * (3 - 2 * fy)
    local r0, r1 = lattice[iy], lattice[iy + 1]
    for x = 1, n do
      local gx = x / cell
      local ix = math.floor(gx)
      local fx = gx - ix
      fx = fx * fx * (3 - 2 * fx)
      local a = r0[ix] + (r0[ix + 1] - r0[ix]) * fx
      local b = r1[ix] + (r1[ix + 1] - r1[ix]) * fx
      local k = (y - 1) * n + x
      z[k] = z[k] + height * (a + (b - a) * fy)
    end
  end
end

function Terrain.make(n, seed)
  local rnd = Terrain.random(seed)
  local z = {}
  for y = 1, n do
    for x = 1, n do z[(y - 1) * n + x] = 0.6 * y + 0.2 * x end  -- falls to the north
  end
  local cell, height = n / 3, 400
  while cell >= 2 do
    Terrain.add_noise(z, n, cell, height, rnd)
    cell, height = cell / 2, height * 0.52
  end
  -- whole centimetres, as survey offices deliver it
  for k = 1, n * n do z[k] = math.floor(z[k] * 100 + 0.5) / 100 end
  return z
end

-------------------------------------------------------------------- queue

-- binary heap of cells by level; equal levels leave in order of arrival
local Queue = {}
Queue.__index = Queue

function Queue.new()
  return setmetatable({ n = 0, count = 0, level = {}, cell = {}, stamp = {} }, Queue)
end

function Queue:push(level, cell)
  local L, C, S = self.level, self.cell, self.stamp
  self.count = self.count + 1
  self.n = self.n + 1
  local i, stamp = self.n, self.count
  while i > 1 do
    local p = math.floor(i / 2)
    if L[p] <= level then break end
    L[i], C[i], S[i] = L[p], C[p], S[p]
    i = p
  end
  L[i], C[i], S[i] = level, cell, stamp
end

function Queue:pop()
  local L, C, S = self.level, self.cell, self.stamp
  local top_level, top_cell = L[1], C[1]
  local n = self.n
  local level, cell, stamp = L[n], C[n], S[n]
  L[n], C[n], S[n] = nil, nil, nil
  n = n - 1
  self.n = n
  if n > 0 then
    local i = 1
    while true do
      local c = 2 * i
      if c > n then break end
      if c < n and (L[c + 1] < L[c] or (L[c + 1] == L[c] and S[c + 1] < S[c])) then c = c + 1 end
      if L[c] > level or (L[c] == level and S[c] > stamp) then break end
      L[i], C[i], S[i] = L[c], C[c], S[c]
      i = c
    end
    L[i], C[i], S[i] = level, cell, stamp
  end
  return top_level, top_cell
end

---------------------------------------------------------------- hydrology

local Hydro = {}
local DX = { 1, 1, 0, -1, -1, -1, 0, 1 }
local DY = { 0, 1, 1, 1, 0, -1, -1, -1 }

-- Water level after all pits are full, and from which cell each was flooded.
function Hydro.fill(z, n)
  local level, from = {}, {}
  local queue = Queue.new()
  for k = 1, n * n do level[k] = false end
  local function rim(x, y)
    local k = (y - 1) * n + x
    if not level[k] then
      level[k], from[k] = z[k], 0
      queue:push(z[k], k)
    end
  end
  for i = 1, n do rim(i, 1); rim(i, n); rim(1, i); rim(n, i) end
  while queue.n > 0 do
    local h, k = queue:pop()
    local x, y = (k - 1) % n + 1, math.floor((k - 1) / n) + 1
    for d = 1, 8 do
      local u, v = x + DX[d], y + DY[d]
      if u >= 1 and u <= n and v >= 1 and v <= n then
        local q = (v - 1) * n + u
        if not level[q] then
          level[q] = math.max(h, z[q])
          from[q] = k
          queue:push(level[q], q)
        end
      end
    end
  end
  return level, from
end

-- The steepest way down; on flat water towards where the flood came from.
function Hydro.receivers(level, from, n)
  local to = {}
  local diagonal = math.sqrt(2)
  for y = 1, n do
    for x = 1, n do
      local k = (y - 1) * n + x
      local target = from[k]
      if target ~= 0 then
        local best = 0
        for d = 1, 8 do
          local q = (y + DY[d] - 1) * n + x + DX[d]
          local slope = level[k] - level[q]
          if d % 2 == 0 then slope = slope / diagonal end
          if slope > best then best, target = slope, q end
        end
      end
      to[k] = target
    end
  end
  return to
end

-- All cells, each before the one it drains into.
function Hydro.order(to, cells)
  local inflows, order = {}, {}
  for k = 1, cells do inflows[k] = 0 end
  for k = 1, cells do
    if to[k] ~= 0 then inflows[to[k]] = inflows[to[k]] + 1 end
  end
  for k = 1, cells do
    if inflows[k] == 0 then order[#order + 1] = k end
  end
  local i = 1
  while order[i] do
    local q = to[order[i]]
    if q ~= 0 then
      inflows[q] = inflows[q] - 1
      if inflows[q] == 0 then order[#order + 1] = q end
    end
    i = i + 1
  end
  if #order ~= cells then error("water runs in a circle") end
  return order
end

function Hydro.accumulate(to, order)
  local area = {}
  for k = 1, #order do area[k] = 1 end
  for _, k in ipairs(order) do
    if to[k] ~= 0 then area[to[k]] = area[to[k]] + area[k] end
  end
  return area
end

function Hydro.strahler(to, order, area, threshold)
  local rank, ties = {}, {}
  for k = 1, #order do rank[k], ties[k] = 0, 0 end
  for _, k in ipairs(order) do
    if area[k] >= threshold then
      if rank[k] == 0 then rank[k] = 1
      elseif ties[k] >= 2 then rank[k] = rank[k] + 1 end
      local q = to[k]
      if q ~= 0 then
        if rank[k] > rank[q] then rank[q], ties[q] = rank[k], 1
        elseif rank[k] == rank[q] then ties[q] = ties[q] + 1 end
      end
    end
  end
  return rank
end

function Hydro.catchments(to, order, z, level, rank)
  local basin, list = {}, {}
  for i = #order, 1, -1 do
    local k = order[i]
    if to[k] == 0 then
      list[#list + 1] = { outlet = k, area = 0, relief = 0, river = 0, lake = 0, order = rank[k],
                          low = z[k], high = z[k] }
      basin[k] = list[#list]
    else
      basin[k] = basin[to[k]]
    end
    local b = basin[k]
    b.area = b.area + 1
    b.high = math.max(b.high, z[k])
    b.low = math.min(b.low, z[k])
    b.lake = b.lake + (level[k] - z[k])
    if rank[k] > 0 then b.river = b.river + 1 end
  end
  table.sort(list, function(a, b)
    if a.area ~= b.area then return a.area > b.area end
    return a.outlet < b.outlet
  end)
  return list
end

--------------------------------------------------------------------- main

local cells = size * size
local z = Terrain.make(size, 1871)
local level, from = Hydro.fill(z, size)
local to = Hydro.receivers(level, from, size)
local order = Hydro.order(to, cells)
local area = Hydro.accumulate(to, order)
local rank = Hydro.strahler(to, order, area, 40)
local basins = Hydro.catchments(to, order, z, level, rank)

-- what leaves the map is what fell on it, by both ways of counting
local out, sum, flooded, volume = 0, 0, 0, 0
for k = 1, cells do
  if to[k] == 0 then out = out + area[k] end
  if level[k] < z[k] then error("water below the ground") end
  if to[k] ~= 0 and level[to[k]] > level[k] then error("water runs uphill") end
  if level[k] > z[k] then flooded, volume = flooded + 1, volume + level[k] - z[k] end
end
for _, b in ipairs(basins) do
  sum = sum + b.area
  if b.area ~= area[b.outlet] then error("catchment and flow differ") end
end
if out ~= cells or sum ~= cells then error("water is lost") end

print(string.format("%d cells, %d catchments, %d cells in pits, %.2f m3 of water in them",
  cells, #basins, flooded, volume))
for i = 1, math.min(5, #basins) do
  local b = basins[i]
  print(string.format("%d. outlet (%d,%d) area %d river %d order %d elevation %.2f..%.2f lakes %.2f", i,
    (b.outlet - 1) % size + 1, math.floor((b.outlet - 1) / size) + 1, b.area, b.river, b.order,
    b.low, b.high, b.lake))
end
