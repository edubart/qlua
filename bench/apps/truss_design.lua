--@ numeric small=8
-- Preliminary design of a railway truss bridge with crossed diagonals.
-- For several depths of the truss: influence lines of all bars by the
-- stiffness method (band matrix, LDL'), the envelope of a train moving over
-- the bridge, choice of rolled sections, and again until the sections stay.
-- The lightest design that meets the limits wins.
-- Usage: truss_design.lua [number of panels]     units: kN, m

local panels = tonumber(arg and arg[1]) or 46

local sqrt, abs, max, min, pi = math.sqrt, math.abs, math.max, math.min, math.pi

local E = 210e6            -- kN/m2
local FY = 355e3
local SPAN = min(140, 5 * panels)
local PANEL = SPAN / panels
local DEAD = 14.0          -- kN per metre of truss, without its own weight

-- area cm2, radius of gyration cm, mass kg/m
local sections = {
  { name = "HE160", a = 54.3, r = 4.05, kg = 42.6 },
  { name = "HE200", a = 78.1, r = 5.07, kg = 61.3 },
  { name = "HE240", a = 106.0, r = 6.08, kg = 83.2 },
  { name = "HE280", a = 131.4, r = 7.09, kg = 103.1 },
  { name = "HE320", a = 161.3, r = 7.57, kg = 126.7 },
  { name = "HD360a", a = 187.9, r = 9.43, kg = 147.5 },
  { name = "HD360b", a = 228.3, r = 9.49, kg = 179.2 },
  { name = "HD400a", a = 275.5, r = 10.3, kg = 216.3 },
  { name = "HD400b", a = 334.6, r = 10.4, kg = 262.7 },
  { name = "HD400c", a = 442.0, r = 10.7, kg = 347.0 },
  { name = "HD400d", a = 595.0, r = 11.0, kg = 467.0 },
  { name = "HD400e", a = 808.0, r = 11.6, kg = 634.0 },
  { name = "HD400f", a = 1299.0, r = 12.7, kg = 1020.0 },
}

-- axle positions (m from the front) and loads
local train = { { 0, 125 }, { 1.6, 125 }, { 3.2, 125 }, { 4.8, 125 } }
for i = 0, 19 do train[#train + 1] = { 7.2 + 2.5 * i, 90 } end

local function build(n, depth, crossed)
  local nodes, bars = {}, {}
  local bottom, top = {}, {}
  for i = 0, n do
    nodes[#nodes + 1] = { x = i * PANEL, y = 0 }
    bottom[i] = #nodes
    if i > 0 and i < n then
      nodes[#nodes + 1] = { x = i * PANEL, y = depth }
      top[i] = #nodes
    end
  end
  local function bar(kind, a, b)
    local p, q = nodes[a], nodes[b]
    local dx, dy = q.x - p.x, q.y - p.y
    local len = sqrt(dx * dx + dy * dy)
    bars[#bars + 1] = { kind = kind, i = a, j = b, len = len, c = dx / len, s = dy / len, sec = 5 }
  end
  for i = 1, n do bar("bottom", bottom[i - 1], bottom[i]) end
  for i = 2, n - 1 do bar("top", top[i - 1], top[i]) end
  for i = 1, n - 1 do bar("post", bottom[i], top[i]) end
  bar("end", bottom[0], top[1])
  bar("end", top[n - 1], bottom[n])
  for i = 2, n - 1 do
    local left = i <= n / 2
    if left or crossed then bar("diagonal", top[i - 1], bottom[i]) end
    if not left or crossed then bar("diagonal", bottom[i - 1], top[i]) end
  end
  -- degrees of freedom: 0 stands for a support
  local ndof = 0
  for k, node in ipairs(nodes) do
    node.dx, node.dy = 0, 0
    if k ~= bottom[0] then ndof = ndof + 1; node.dx = ndof end
    if k ~= bottom[0] and k ~= bottom[n] then ndof = ndof + 1; node.dy = ndof end
  end
  local band = 0
  for _, b in ipairs(bars) do
    local p, q = nodes[b.i], nodes[b.j]
    b.dof = { p.dx, p.dy, q.dx, q.dy }
    for _, u in ipairs(b.dof) do
      for _, v in ipairs(b.dof) do
        if u > 0 and v > 0 then band = max(band, u - v) end
      end
    end
  end
  return { n = n, depth = depth, nodes = nodes, bars = bars, bottom = bottom,
           ndof = ndof, band = band }
end

-- K[i][k] is the element (i, i+k) of the symmetric matrix
local function stiffness(t)
  local K = {}
  for i = 1, t.ndof do
    local row = {}
    for k = 0, t.band do row[k] = 0 end
    K[i] = row
  end
  for _, b in ipairs(t.bars) do
    local ea = E * sections[b.sec].a * 1e-4 / b.len
    local dir = { -b.c, -b.s, b.c, b.s }
    for p = 1, 4 do
      for q = 1, 4 do
        local u, v = b.dof[p], b.dof[q]
        if u > 0 and v >= u then
          K[u][v - u] = K[u][v - u] + ea * dir[p] * dir[q]
        end
      end
    end
  end
  return K
end

local function factor(K, n, band)
  for i = 1, n do
    local ri = K[i]
    local d = ri[0]
    if d <= 0 then error("the truss is a mechanism") end
    for k = 1, min(band, n - i) do
      local f = ri[k] / d
      if f ~= 0 then
        local rk = K[i + k]
        for m = k, min(band, n - i) do
          rk[m - k] = rk[m - k] - f * ri[m]
        end
      end
      ri[k] = f
    end
  end
end

local function solve(K, n, band, f)
  for i = 1, n do
    local ri, fi = K[i], f[i]
    if fi ~= 0 then
      for k = 1, min(band, n - i) do f[i + k] = f[i + k] - ri[k] * fi end
    end
  end
  for i = n, 1, -1 do
    local ri = K[i]
    local s = f[i] / ri[0]
    for k = 1, min(band, n - i) do s = s - ri[k] * f[i + k] end
    f[i] = s
  end
  return f
end

-- lines[j][b]: force in bar b for a load of 1 kN down on bottom node j
local function influence(t)
  local K = stiffness(t)
  factor(K, t.ndof, t.band)
  local lines, sag = { [0] = {} }, {}
  local mid = t.nodes[t.bottom[math.floor(t.n / 2)]].dy
  for j = 1, t.n - 1 do
    local f = {}
    for i = 1, t.ndof do f[i] = 0 end
    f[t.nodes[t.bottom[j]].dy] = -1
    local u = solve(K, t.ndof, t.band, f)
    u[0] = 0
    local line = {}
    for k, b in ipairs(t.bars) do
      local d = b.dof
      local stretch = (u[d[3]] - u[d[1]]) * b.c + (u[d[4]] - u[d[2]]) * b.s
      line[k] = E * sections[b.sec].a * 1e-4 / b.len * stretch
    end
    lines[j] = line
    sag[j] = -u[mid]
  end
  -- equilibrium of the forces at every free node for a load in the middle
  local j = math.floor(t.n / 2)
  local rest = {}
  for i = 0, t.ndof do rest[i] = 0 end
  rest[t.nodes[t.bottom[j]].dy] = -1
  for k, b in ipairs(t.bars) do
    local n, d = lines[j][k], b.dof
    rest[d[1]] = rest[d[1]] + n * b.c
    rest[d[2]] = rest[d[2]] + n * b.s
    rest[d[3]] = rest[d[3]] - n * b.c
    rest[d[4]] = rest[d[4]] - n * b.s
  end
  for i = 1, t.ndof do
    if abs(rest[i]) > 1e-7 then error("no equilibrium at degree of freedom " .. i) end
  end
  return lines, sag
end

local function envelope(t, lines, sag)
  local nb = #t.bars
  local own = 0
  for _, b in ipairs(t.bars) do own = own + sections[b.sec].kg * b.len * 0.00981 end
  local node_dead = DEAD * PANEL + own / t.n
  local dead, lo, hi, worst = {}, {}, {}, 0
  for k = 1, nb do
    local s = 0
    for j = 1, t.n - 1 do s = s + lines[j][k] end
    dead[k] = s * node_dead
    lo[k], hi[k] = dead[k], dead[k]
  end
  local span = t.n * PANEL
  local at = {}
  for step = 0, 2 * t.n + 20 do
    local front = step * PANEL / 2
    for j = 0, t.n do at[j] = 0 end
    for _, axle in ipairs(train) do
      local x = front - axle[1]
      if x > 0 and x < span then
        local j = math.floor(x / PANEL)
        local part = x / PANEL - j
        at[j] = at[j] + axle[2] * (1 - part)
        at[j + 1] = at[j + 1] + axle[2] * part
      end
    end
    local w = 0
    for j = 1, t.n - 1 do w = w + at[j] * sag[j] end
    worst = max(worst, w)
    for k = 1, nb do
      local s = dead[k]
      for j = 1, t.n - 1 do
        local p = at[j]
        if p ~= 0 then s = s + p * lines[j][k] end
      end
      if s < lo[k] then lo[k] = s end
      if s > hi[k] then hi[k] = s end
    end
  end
  return lo, hi, worst
end

local function capacity(sec, len)
  local a = sec.a * 1e-4
  local slender = len / (sec.r * 1e-2)
  local tension = a * FY / 1.5
  local euler = pi * pi * E / (slender * slender)
  -- Rankine's rule between yield and Euler
  local buckling = a / (1 / FY + 1 / euler) / 1.7
  return tension, buckling
end

local function choose(t, lo, hi)
  local changed, overloaded = 0, 0
  for k, b in ipairs(t.bars) do
    local pick
    for s, sec in ipairs(sections) do
      local tension, buckling = capacity(sec, b.len)
      if hi[k] <= tension and -lo[k] <= buckling then pick = s; break end
    end
    if not pick then pick = #sections; overloaded = overloaded + 1 end
    if pick ~= b.sec then
      -- never go down after the first rounds, so that it ends
      if pick > b.sec or (b.rounds or 0) < 3 then b.sec = pick; changed = changed + 1 end
    end
    b.rounds = (b.rounds or 0) + 1
  end
  return changed, overloaded
end

local function design(n, depth)
  local t = build(n, depth, true)
  local rounds, over = 0, nil
  repeat
    rounds = rounds + 1
    local lines, sag = influence(t)
    local lo, hi, worst = envelope(t, lines, sag)
    local changed
    changed, over = choose(t, lo, hi)
    t.worst, t.lo, t.hi = worst, lo, hi
  until changed == 0 or rounds == 12
  t.rounds, t.overloaded, t.mass = rounds, over, 0
  for _, b in ipairs(t.bars) do t.mass = t.mass + sections[b.sec].kg * b.len / 1000 end
  t.ok = over == 0 and t.worst <= n * PANEL / 600
  return t
end

-- Without crossed diagonals the chord forces follow from the moments alone.
local function check_by_sections(n, depth)
  local t = build(n, depth, false)
  local lines = influence(t)
  local span = n * PANEL
  for j = 1, n - 1 do
    for k, b in ipairs(t.bars) do
      if b.kind == "top" then
        -- moment about the bottom node where the diagonal of the panel ends
        local xr = t.nodes[b.j].x
        local x = xr <= span / 2 and xr or xr - PANEL
        local p = j * PANEL
        local m = x <= p and x * (span - p) / span or p * (span - x) / span
        if abs(lines[j][k] + m / depth) > 1e-6 then
          error(string.format("bar %d: %g instead of %g", k, lines[j][k], -m / depth))
        end
      end
    end
  end
end

check_by_sections(panels, 6)
local function over_limit(t)
  if t.overloaded > 0 then return t.overloaded .. " bars overloaded" end
  return "sags too much"
end

local best
for i = 0, 4 do
  local depth = panels * PANEL / (16 - 2 * i)
  local t = design(panels, depth)
  print(string.format("depth %6.2f m  mass %9.3f t  sag %7.2f mm  rounds %2d  %s", depth, t.mass,
    t.worst * 1000, t.rounds, t.ok and "ok" or over_limit(t)))
  if t.ok and (not best or t.mass < best.mass) then best = t end
end
if best then
  local count = {}
  for k, b in ipairs(best.bars) do
    local c = count[b.kind] or { n = 0, lo = 0, hi = 0, sec = 0 }
    c.n, c.sec = c.n + 1, max(c.sec, b.sec)
    c.lo, c.hi = min(c.lo, best.lo[k]), max(c.hi, best.hi[k])
    count[b.kind] = c
  end
  print(string.format("best: depth %.2f m", best.depth))
  for _, kind in ipairs { "bottom", "top", "post", "diagonal", "end" } do
    local c = count[kind]
    print(string.format("  %-9s %3d bars %11.3f .. %10.3f kN, up to %s", kind, c.n, c.lo, c.hi,
      sections[c.sec].name))
  end
end
