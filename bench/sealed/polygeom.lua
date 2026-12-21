-- Planar geometry on polygons, as a map tool would do: convex hulls, area and
-- centroid, clipping to a window, simplification and point queries.

local function point(x, y) return { x = x, y = y } end

local function cross(o, a, b)
  return (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
end

local function byPosition(a, b)
  if a.x ~= b.x then return a.x < b.x end
  return a.y < b.y
end

-- Andrew's monotone chain; counter-clockwise result
local function convexHull(points)
  local sorted = {}
  for i, p in ipairs(points) do sorted[i] = p end
  table.sort(sorted, byPosition)
  local hull = {}
  local function add(p, base)
    while #hull >= base + 2 and cross(hull[#hull - 1], hull[#hull], p) <= 0 do
      table.remove(hull)
    end
    hull[#hull + 1] = p
  end
  for i = 1, #sorted do add(sorted[i], 0) end
  local base = #hull - 1
  for i = #sorted - 1, 1, -1 do add(sorted[i], base) end
  table.remove(hull)
  return hull
end

local function areaAndCentroid(poly)
  local area, cx, cy = 0, 0, 0
  local prev = poly[#poly]
  for _, p in ipairs(poly) do
    local w = prev.x * p.y - p.x * prev.y
    area = area + w
    cx = cx + (prev.x + p.x) * w
    cy = cy + (prev.y + p.y) * w
    prev = p
  end
  if area == 0 then return 0, prev end
  return area / 2, point(cx / (3 * area), cy / (3 * area))
end

local function contains(poly, x, y)
  local inside = false
  local prev = poly[#poly]
  for i = 1, #poly do
    local p = poly[i]
    if (p.y > y) ~= (prev.y > y) and
       x < (prev.x - p.x) * (y - p.y) / (prev.y - p.y) + p.x then
      inside = not inside
    end
    prev = p
  end
  return inside
end

-- Sutherland-Hodgman against one half-plane: axis 'x' or 'y', keep >= or <=
local function clipHalf(poly, axis, limit, sign)
  local out = {}
  local prev = poly[#poly]
  for _, p in ipairs(poly) do
    local dp, dq = sign * (prev[axis] - limit), sign * (p[axis] - limit)
    if (dp < 0) ~= (dq < 0) then
      local t = dp / (dp - dq)
      out[#out + 1] = point(prev.x + t * (p.x - prev.x), prev.y + t * (p.y - prev.y))
    end
    if dq >= 0 then out[#out + 1] = p end
    prev = p
  end
  return out
end

local function clip(poly, box)
  for _, side in ipairs { { "x", box.x0, 1 }, { "x", box.x1, -1 }, { "y", box.y0, 1 }, { "y", box.y1, -1 } } do
    if #poly == 0 then break end
    poly = clipHalf(poly, side[1], side[2], side[3])
  end
  return poly
end

-- Douglas-Peucker line simplification
local function simplify(line, tolerance)
  local keep = { [1] = true, [#line] = true }
  local function split(first, last)
    local a, b = line[first], line[last]
    local dx, dy = b.x - a.x, b.y - a.y
    local length = math.sqrt(dx * dx + dy * dy)
    local worst, index = tolerance, nil
    for i = first + 1, last - 1 do
      local d = math.abs(cross(a, b, line[i])) / length
      if d > worst then worst, index = d, i end
    end
    if index then
      keep[index] = true
      split(first, index)
      split(index, last)
    end
  end
  split(1, #line)
  local out = {}
  for i, p in ipairs(line) do
    if keep[i] then out[#out + 1] = p end
  end
  return out
end

local seed = 2024
local function random(low, high)
  seed = seed * 16807 % 2147483647
  return low + (high - low) * seed / 2147483647
end

-- An irregular lake shore: star-shaped polygon with a random radius
local function makeShore(cx, cy, radius, count)
  local poly = {}
  for i = 1, count do
    local angle, r = 2 * math.pi * i / count, radius * random(0.7, 1.1)
    poly[i] = point(cx + r * math.cos(angle), cy + r * math.sin(angle))
  end
  return poly
end

local N = tonumber(arg and arg[1]) or 720
local window = { x0 = 100, y0 = 100, x1 = 900, y1 = 900 }
local water, hullArea, vertices, hits = 0, 0, 0, 0
local balance = point(0, 0)
for _ = 1, N do
  local shore = makeShore(random(0, 1000), random(0, 1000), random(20, 200), 180)
  local visible = clip(shore, window)
  if #visible > 2 then
    local area, center = areaAndCentroid(visible)
    water = water + area
    balance = point(balance.x + area * center.x, balance.y + area * center.y)
    hullArea = hullArea + areaAndCentroid(convexHull(visible))
    vertices = vertices + #simplify(shore, 8)
    for _ = 1, 40 do
      if contains(shore, random(0, 1000), random(0, 1000)) then hits = hits + 1 end
    end
  end
end
print(string.format("polygeom water=%.3f hull=%.3f center=%.4f,%.4f vertices=%d hits=%d",
  water, hullArea, balance.x / water, balance.y / water, vertices, hits))
