--@ numeric small=2
-- Sizes the bars of a planar truss bridge: assembles the stiffness matrix,
-- solves for a moving load and thickens or thins bars until stresses are even.
-- Several truss heights are tried and the lightest design wins.

local designs = tonumber(arg and arg[1]) or 90
local PANELS, SPAN, ROUNDS = 12, 60, 6
local E, DENSITY, ALLOWED = 210e9, 7850, 160e6

local nodes, bars

local function addNode(x, y)
  nodes[#nodes + 1] = { x = x, y = y, fx = 0, fy = 0 }
  return #nodes
end

local function addBar(i, j, kind)
  local a, b = nodes[i], nodes[j]
  local dx, dy = b.x - a.x, b.y - a.y
  local len = math.sqrt(dx * dx + dy * dy)
  bars[#bars + 1] = { i = i, j = j, kind = kind, len = len, c = dx / len, s = dy / len, area = 0.004, worst = 0 }
end

local function buildBridge(height)
  nodes, bars = {}, {}
  local bottom, top = {}, {}
  local w = SPAN / PANELS
  for k = 0, PANELS do bottom[k] = addNode(k * w, 0) end
  for k = 1, PANELS - 1 do
    top[k] = addNode(k * w, height + 2 * math.sin(math.pi * k / PANELS))
  end
  for k = 1, PANELS do addBar(bottom[k - 1], bottom[k], "deck") end
  for k = 2, PANELS - 1 do addBar(top[k - 1], top[k], "chord") end
  for k = 1, PANELS - 1 do addBar(bottom[k], top[k], "post") end
  addBar(bottom[0], top[1], "end")
  addBar(bottom[PANELS], top[PANELS - 1], "end")
  for k = 2, PANELS - 1 do
    addBar(bottom[k - 1], top[k], "brace")
    addBar(top[k - 1], bottom[k], "brace")
  end
  nodes[bottom[0]].fixedX, nodes[bottom[0]].fixedY = true, true
  nodes[bottom[PANELS]].fixedY = true
  return bottom
end

local function numberFreedoms()
  local n = 0
  for _, node in ipairs(nodes) do
    if not node.fixedX then n = n + 1; node.dx = n end
    if not node.fixedY then n = n + 1; node.dy = n end
  end
  return n
end

local function assemble(n)
  local K = {}
  for r = 1, n do
    local row = {}
    for c = 1, n do row[c] = 0 end
    K[r] = row
  end
  for _, b in ipairs(bars) do
    local k = E * b.area / b.len
    local a1, a2 = nodes[b.i], nodes[b.j]
    local dofs = { a1.dx or 0, a1.dy or 0, a2.dx or 0, a2.dy or 0 }
    local g = { -b.c, -b.s, b.c, b.s }
    for p = 1, 4 do
      for q = 1, 4 do
        local r, c = dofs[p], dofs[q]
        if r > 0 and c > 0 then K[r][c] = K[r][c] + k * g[p] * g[q] end
      end
    end
  end
  return K
end

-- in-place Cholesky factor, lower triangle
local function factor(K, n)
  for j = 1, n do
    local rowj = K[j]
    local d = rowj[j]
    for k = 1, j - 1 do d = d - rowj[k] * rowj[k] end
    if d <= 0 then error("structure is unstable at equation " .. j) end
    d = math.sqrt(d)
    rowj[j] = d
    for i = j + 1, n do
      local rowi = K[i]
      local v = rowi[j]
      for k = 1, j - 1 do v = v - rowi[k] * rowj[k] end
      rowi[j] = v / d
    end
  end
end

local function solve(L, n, rhs)
  local x = {}
  for i = 1, n do
    local v = rhs[i]
    for k = 1, i - 1 do v = v - L[i][k] * x[k] end
    x[i] = v / L[i][i]
  end
  for i = n, 1, -1 do
    local v = x[i]
    for k = i + 1, n do v = v - L[k][i] * x[k] end
    x[i] = v / L[i][i]
  end
  return x
end

local function loadVector(n, deck, truckAt)
  local f = {}
  for i = 1, n do f[i] = 0 end
  local function push(id, amount)
    local dof = nodes[id].dy
    if dof then f[dof] = f[dof] - amount end
  end
  for _, b in ipairs(bars) do
    local w = b.area * b.len * DENSITY * 9.81 / 2
    push(b.i, w)
    push(b.j, w)
  end
  for axle = 0, 2 do
    local pos = truckAt - axle
    if pos >= 0 and pos <= PANELS then push(deck[pos], 180000) end
  end
  return f
end

local function displacement(u, node)
  return node.dx and u[node.dx] or 0, node.dy and u[node.dy] or 0
end

local function design(height)
  local deck = buildBridge(height)
  local n = numberFreedoms()
  local sag, weight = 0, 0
  for _ = 1, ROUNDS do
    local L = assemble(n)
    factor(L, n)
    for _, b in ipairs(bars) do b.worst = 0 end
    sag = 0
    for truck = 0, PANELS + 2 do
      local u = solve(L, n, loadVector(n, deck, truck))
      for _, b in ipairs(bars) do
        local ax, ay = displacement(u, nodes[b.i])
        local bx, by = displacement(u, nodes[b.j])
        local stress = E * ((bx - ax) * b.c + (by - ay) * b.s) / b.len
        if stress < 0 then stress = -stress * 1.35 end
        if stress > b.worst then b.worst = stress end
        sag = math.max(sag, -ay, -by)
      end
    end
    weight = 0
    for _, b in ipairs(bars) do
      local ratio = (b.worst / ALLOWED) ^ 0.7
      b.area = math.max(0.0004, b.area * math.min(1.6, math.max(0.6, ratio)))
      weight = weight + b.area * b.len * DENSITY
    end
  end
  return { height = height, weight = weight, sag = sag, bars = bars }
end

local best, sum = nil, 0
for d = 1, designs do
  local result = design(3 + 13 * d / designs)
  sum = sum + result.weight + result.sag
  if not best or result.weight < best.weight then best = result end
end
local byKind, order = {}, { "deck", "chord", "post", "end", "brace" }
for _, b in ipairs(best.bars) do byKind[b.kind] = (byKind[b.kind] or 0) + b.area * 1e4 end
for _, k in ipairs(order) do io.write(string.format("%s=%.4f ", k, byKind[k])) end
print("cm2")
print(string.format("best height %.3f m steel %.4f kg sag %.5f mm", best.height, best.weight, best.sag * 1000))
print(string.format("designs %d checksum %.5f", designs, sum))
