--@ numeric small=200
-- k-d tree over points in space: built by selecting medians in place, asked
-- for the k nearest neighbours of a point and for the points within a radius.
-- Some answers are compared with a search through all points.

local n = tonumber(arg and arg[1]) or 9000
local K = 6

local seed = 4242
local function random()
  seed = seed * 16807 % 2147483647
  return seed / 2147483647
end

-- quickselect: afterwards points[k] is in its sorted place along the axis
local function select_median(points, lo, hi, k, axis)
  while lo < hi do
    local pivot = points[math.floor((lo + hi) / 2)][axis]
    local i, j = lo, hi
    repeat
      while points[i][axis] < pivot do i = i + 1 end
      while pivot < points[j][axis] do j = j - 1 end
      if i <= j then
        points[i], points[j] = points[j], points[i]
        i, j = i + 1, j - 1
      end
    until i > j
    if k <= j then hi = j elseif k >= i then lo = i else return end
  end
end

local function build(points, lo, hi, axis)
  if lo > hi then return nil end
  local mid = math.floor((lo + hi) / 2)
  select_median(points, lo, hi, mid, axis)
  local next_axis = axis % 3 + 1
  return {
    point = points[mid],
    axis = axis,
    left = build(points, lo, mid - 1, next_axis),
    right = build(points, mid + 1, hi, next_axis),
  }
end

local function distance2(p, q)
  local dx, dy, dz = p[1] - q[1], p[2] - q[2], p[3] - q[3]
  return dx * dx + dy * dy + dz * dz
end

-- best is a list of {d2, point} sorted by distance, at most k long
local function offer(best, k, d2, point)
  local i = #best
  if i == k then
    if d2 >= best[i].d2 then return end
    best[i] = nil
    i = i - 1
  end
  while i > 0 and best[i].d2 > d2 do
    best[i + 1] = best[i]
    i = i - 1
  end
  best[i + 1] = { d2 = d2, point = point }
end

local function nearest(node, target, k, best)
  if not node then return end
  offer(best, k, distance2(node.point, target), node.point)
  local diff = target[node.axis] - node.point[node.axis]
  local near, far = node.left, node.right
  if diff > 0 then near, far = far, near end
  nearest(near, target, k, best)
  if #best < k or diff * diff < best[#best].d2 then
    nearest(far, target, k, best)
  end
end

local function count_within(node, target, radius)
  if not node then return 0 end
  local count = distance2(node.point, target) <= radius * radius and 1 or 0
  local diff = target[node.axis] - node.point[node.axis]
  if diff <= radius then count = count + count_within(node.left, target, radius) end
  if diff >= -radius then count = count + count_within(node.right, target, radius) end
  return count
end

-- half of the points are spread evenly, half lie in clumps
local centres = {}
for i = 1, 8 do centres[i] = { random(), random(), random() } end
local points = {}
for i = 1, n do
  if i % 2 == 0 then
    points[i] = { random(), random(), random(), id = i }
  else
    local c = centres[1 + i % 8]
    points[i] = {
      c[1] + (random() - 0.5) * 0.1,
      c[2] + (random() - 0.5) * 0.1,
      c[3] + (random() - 0.5) * 0.1,
      id = i,
    }
  end
end

local tree = build(points, 1, n, 1)

local reach, within, checksum = 0, 0, 0
for q = 1, n do
  local target = q % 3 == 0 and { random(), random(), random() } or points[q]
  local best = {}
  nearest(tree, target, K, best)
  local count = count_within(tree, target, 0.05)
  within = within + count
  reach = reach + math.sqrt(best[#best].d2)
  for rank, entry in ipairs(best) do
    checksum = (checksum * 17 + rank * entry.point.id) % 1000000007
  end
  if q % 500 == 1 then
    local all, number = {}, 0
    for _, p in ipairs(points) do
      local d2 = distance2(p, target)
      offer(all, K, d2, p)
      if d2 <= 0.05 * 0.05 then number = number + 1 end
    end
    if number ~= count then error("wrong number of points within the radius") end
    for i = 1, K do
      if all[i].d2 ~= best[i].d2 then error("wrong neighbour") end
    end
  end
end

print(string.format("%d points, mean distance to neighbour %d: %.8f", n, K, reach / n))
print(string.format("%d points within the radius, checksum %d", within, checksum))
