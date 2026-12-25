--@ numeric small=115
-- Land registry geometry: builds irregular parcels, clips them against flood
-- zones, and reports areas, perimeters, hull ratios and wells inside parcels.

local N = tonumber(arg and arg[1]) or 6000

local s = 4242
local function random(lo, hi)
  s = (s * 16807 + 11) % 2147483647
  return lo + (hi - lo) * (s / 2147483647)
end

local Polygon = {}
Polygon.__index = Polygon

function Polygon.new(points)
  return setmetatable({ points = points }, Polygon)
end

function Polygon:area()
  local pts, sum = self.points, 0
  local prev = pts[#pts]
  for _, p in ipairs(pts) do
    sum = sum + prev.x * p.y - p.x * prev.y
    prev = p
  end
  return sum / 2
end

function Polygon:perimeter()
  local pts, len = self.points, 0
  for i = 1, #pts do
    local a, b = pts[i], pts[i % #pts + 1]
    len = len + math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
  end
  return len
end

function Polygon:centroid()
  local pts, cx, cy, a = self.points, 0, 0, 0
  for i = 1, #pts do
    local p, q = pts[i], pts[i % #pts + 1]
    local cross = p.x * q.y - q.x * p.y
    a = a + cross
    cx = cx + (p.x + q.x) * cross
    cy = cy + (p.y + q.y) * cross
  end
  return cx / (3 * a), cy / (3 * a)
end

function Polygon:contains(x, y)
  local inside = false
  local pts = self.points
  local j = #pts
  for i = 1, #pts do
    local a, b = pts[i], pts[j]
    if (a.y > y) ~= (b.y > y) and x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x then
      inside = not inside
    end
    j = i
  end
  return inside
end

function Polygon:bounds()
  local b = { x0 = math.huge, y0 = math.huge, x1 = -math.huge, y1 = -math.huge }
  for _, p in ipairs(self.points) do
    if p.x < b.x0 then b.x0 = p.x end
    if p.x > b.x1 then b.x1 = p.x end
    if p.y < b.y0 then b.y0 = p.y end
    if p.y > b.y1 then b.y1 = p.y end
  end
  return b
end

-- keep the part on the left of the directed line a -> b
function Polygon:cut(a, b)
  local out = {}
  local pts = self.points
  local function side(p) return (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x) end
  for i = 1, #pts do
    local p, q = pts[i], pts[i % #pts + 1]
    local dp, dq = side(p), side(q)
    if dp >= 0 then out[#out + 1] = p end
    if (dp > 0 and dq < 0) or (dp < 0 and dq > 0) then
      local t = dp / (dp - dq)
      out[#out + 1] = { x = p.x + t * (q.x - p.x), y = p.y + t * (q.y - p.y) }
    end
  end
  return Polygon.new(out)
end

function Polygon:clipTo(convex)
  local result = self
  local c = convex.points
  for i = 1, #c do
    result = result:cut(c[i], c[i % #c + 1])
    if #result.points < 3 then return nil end
  end
  return result
end

function Polygon:hull()
  local pts = {}
  for i, p in ipairs(self.points) do pts[i] = p end
  table.sort(pts, function(a, b)
    if a.x ~= b.x then return a.x < b.x end
    return a.y < b.y
  end)
  local function chain(from, to, step)
    local h = {}
    for i = from, to, step do
      local p = pts[i]
      while #h >= 2 do
        local a, b = h[#h - 1], h[#h]
        if (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x) > 0 then break end
        h[#h] = nil
      end
      h[#h + 1] = p
    end
    h[#h] = nil
    return h
  end
  local lower, upper = chain(1, #pts, 1), chain(#pts, 1, -1)
  for _, p in ipairs(upper) do lower[#lower + 1] = p end
  return Polygon.new(lower)
end

local function blob(cx, cy, radius, corners, roughness)
  local pts = {}
  for k = 1, corners do
    local angle = 2 * math.pi * (k - 1) / corners
    local r = radius * (1 - random(0, roughness))
    pts[k] = { x = cx + r * math.cos(angle), y = cy + r * math.sin(angle) }
  end
  return Polygon.new(pts)
end

local floods = {}
for i = 1, 6 do floods[i] = blob(random(0, 1000), random(0, 1000), random(120, 260), 10, 0) end
local wells = {}
for i = 1, 250 do wells[i] = { x = random(0, 1000), y = random(0, 1000) } end

local report = { area = 0, flooded = 0, fence = 0, wells = 0, risky = 0, moment = 0, ratio = 0 }
for id = 1, N do
  local parcel = blob(random(50, 950), random(50, 950), random(15, 60), 6 + id % 13, 0.55)
  local area = parcel:area()
  local wet = 0
  for _, zone in ipairs(floods) do
    local piece = parcel:clipTo(zone)
    if piece then wet = wet + piece:area() end
  end
  local box = parcel:bounds()
  for _, w in ipairs(wells) do
    if w.x > box.x0 and w.x < box.x1 and w.y > box.y0 and w.y < box.y1
      and parcel:contains(w.x, w.y) then
      report.wells = report.wells + 1
    end
  end
  local cx, cy = parcel:centroid()
  report.moment = report.moment + math.sqrt(cx * cx + cy * cy)
  report.area = report.area + area
  report.flooded = report.flooded + wet
  report.fence = report.fence + parcel:perimeter()
  report.ratio = report.ratio + area / parcel:hull():area()
  if wet > area * 0.5 then report.risky = report.risky + 1 end
end

print(string.format("parcels %d area %.3f flooded %.3f risky %d", N, report.area, report.flooded, report.risky))
print(string.format("fence %.3f wells %d compactness %.6f", report.fence, report.wells, report.ratio / N))
print(string.format("checksum %.5f", report.moment))
