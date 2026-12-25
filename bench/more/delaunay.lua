--@ numeric small=250
-- Delaunay triangulation of random grid points (Bowyer-Watson).
-- Each new point is located by walking through the mesh; the triangles whose
-- circumcircle holds it are removed and the hole is filled with a fan.
-- Coordinates are whole numbers small enough for exact predicates.

local n = tonumber(arg and arg[1]) or 11000
local SIZE = 4096

local seed = 20011
local function random(limit)
  seed = seed * 16807 % 2147483647
  return seed % limit
end

-- twice the signed area of a, b, c; positive when counterclockwise
local function orient(a, b, c)
  return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
end

-- is p strictly inside the circle through the corners of t?
local function in_circle(t, p)
  local a, b, c = t[1], t[2], t[3]
  local ax, ay = a.x - p.x, a.y - p.y
  local bx, by = b.x - p.x, b.y - p.y
  local cx, cy = c.x - p.x, c.y - p.y
  return (ax * ax + ay * ay) * (bx * cy - cx * by)
       - (bx * bx + by * by) * (ax * cy - cx * ay)
       + (cx * cx + cy * cy) * (ax * by - bx * ay) > 0
end

-- A triangle holds its corners at 1..3; adj[i] lies across the edge i, i+1.
local function new_triangle(a, b, c)
  return { a, b, c, adj = {}, dead = false }
end

local function next_corner(i) return i % 3 + 1 end

local function locate(t, p)
  local i = 1
  while i <= 3 do
    if orient(t[i], t[next_corner(i)], p) < 0 then
      t = t.adj[i]
      i = 1
    else
      i = i + 1
    end
  end
  return t
end

local function replace_neighbour(t, old, new)
  for i = 1, 3 do
    if t.adj[i] == old then t.adj[i] = new return end
  end
  error("broken adjacency")
end

local function insert(start, p, triangles)
  local first = locate(start, p)
  first.dead = true
  local cavity, border = { first }, {}
  local head = 1
  while head <= #cavity do
    local t = cavity[head]
    head = head + 1
    for i = 1, 3 do
      local other = t.adj[i]
      if not other then
        border[#border + 1] = { a = t[i], b = t[next_corner(i)] }
      elseif not other.dead then
        if in_circle(other, p) then
          other.dead = true
          cavity[#cavity + 1] = other
        else
          border[#border + 1] = { a = t[i], b = t[next_corner(i)], outside = other, inside = t }
        end
      end
    end
  end

  -- fan around p: remember which new triangle starts and ends at each corner
  local starts, last = {}, nil
  for _, edge in ipairs(border) do
    local t = new_triangle(edge.a, edge.b, p)
    if edge.outside then
      t.adj[1] = edge.outside
      replace_neighbour(edge.outside, edge.inside, t)
    end
    starts[edge.a] = t
    triangles[#triangles + 1] = t
    last = t
  end
  for i = #triangles - #border + 1, #triangles do
    local t = triangles[i]
    local after = starts[t[2]]
    t.adj[2] = after
    after.adj[3] = t
  end
  return last
end

local a, b = { x = 0, y = 0 }, { x = SIZE, y = 0 }
local c, d = { x = SIZE, y = SIZE }, { x = 0, y = SIZE }
local t1, t2 = new_triangle(a, b, c), new_triangle(a, c, d)
t1.adj[3], t2.adj[1] = t2, t1
local triangles = { t1, t2 }

local used, count, last = {}, 0, t1
while count < n do
  local p = { x = 1 + random(SIZE - 1), y = 1 + random(SIZE - 1) }
  local key = p.y * SIZE + p.x
  if not used[key] then
    used[key] = true
    count = count + 1
    last = insert(last, p, triangles)
  end
end

local alive, area, edges, length, checksum = 0, 0, 0, 0, 0
for _, t in ipairs(triangles) do
  if not t.dead then
    alive = alive + 1
    area = area + orient(t[1], t[2], t[3])
    for i = 1, 3 do
      local p, q, other = t[i], t[next_corner(i)], t.adj[i]
      edges = edges + (other and 1 or 2)
      length = length + math.sqrt((p.x - q.x) ^ 2 + (p.y - q.y) ^ 2) * (other and 0.5 or 1)
      checksum = (checksum * 31 + p.x * 7 + p.y) % 1000000007
      if other then
        for k = 1, 3 do
          if in_circle(t, other[k]) then error("not a Delaunay triangulation") end
        end
      end
    end
  end
end
edges = edges / 2
if area ~= 2 * SIZE * SIZE then error("triangles do not cover the square") end
if (n + 4) - edges + alive ~= 1 then error("Euler's formula fails") end

print(string.format("%d points, %d triangles, %d edges", n + 4, alive, edges))
print(string.format("total edge length %.3f, checksum %d", length, checksum))
