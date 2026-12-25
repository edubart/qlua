--@ numeric small=24
-- A small ray tracer: spheres over a chequered floor, one lamp, shadows and
-- mirror reflections, with a vector class that overloads the operators.
-- Prints a coarse picture and a checksum of the grey values. N is the image width.

local width = tonumber(arg and arg[1]) or 225
local height = math.floor(width * 3 / 4)

local Vec = {}
Vec.__index = Vec

local function vec(x, y, z)
  return setmetatable({ x = x, y = y, z = z }, Vec)
end

function Vec.__add(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
function Vec.__sub(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
function Vec.__mul(a, k) return vec(a.x * k, a.y * k, a.z * k) end
function Vec.__unm(a) return vec(-a.x, -a.y, -a.z) end
function Vec:dot(b) return self.x * b.x + self.y * b.y + self.z * b.z end
function Vec:length() return math.sqrt(self:dot(self)) end
function Vec:unit() return self * (1 / self:length()) end
function Vec:mirror(normal) return self - normal * (2 * self:dot(normal)) end

-- Shapes answer hit(origin, direction): the distance along the ray, or nil.
local Sphere = {}
Sphere.__index = Sphere

function Sphere.new(centre, radius, shade, shine)
  return setmetatable({ centre = centre, radius = radius, shade = shade, shine = shine }, Sphere)
end

function Sphere:hit(origin, direction)
  local to_centre = self.centre - origin
  local along = to_centre:dot(direction)
  local under_root = along * along - to_centre:dot(to_centre) + self.radius * self.radius
  if under_root < 0 then return nil end
  local root = math.sqrt(under_root)
  if along - root > 1e-6 then return along - root end
  if along + root > 1e-6 then return along + root end
end

function Sphere:normal(point) return (point - self.centre):unit() end
function Sphere:shade_at() return self.shade end

local Floor = { shine = 0.15 }
Floor.__index = Floor

function Floor:hit(origin, direction)
  if direction.y < -1e-6 then
    local t = -origin.y / direction.y
    if t > 1e-6 then return t end
  end
end

function Floor:normal() return vec(0, 1, 0) end
function Floor:shade_at(point)
  return (math.floor(point.x) + math.floor(point.z)) % 2 == 0 and 0.9 or 0.3
end

local lamp = vec(-6, 9, -5)
local scene = { setmetatable({}, Floor) }
for i = 0, 6 do
  local angle = i * 0.9
  scene[#scene + 1] = Sphere.new(
    vec(1.9 * math.cos(angle), 0.5 + 0.1 * i, 4 + 1.9 * math.sin(angle)),
    0.4 + 0.05 * i, 0.4 + 0.08 * i, 0.1 * i)
end

local rays = 0

local function closest(origin, direction)
  rays = rays + 1
  local best, shape
  for _, candidate in ipairs(scene) do
    local t = candidate:hit(origin, direction)
    if t and (not best or t < best) then best, shape = t, candidate end
  end
  return shape, best
end

local function trace(origin, direction, depth)
  local shape, t = closest(origin, direction)
  if not shape then
    return 0.2 + 0.3 * math.max(0, direction.y)
  end
  local point = origin + direction * t
  local normal = shape:normal(point)
  if normal:dot(direction) > 0 then normal = -normal end
  local to_lamp = lamp - point
  local distance = to_lamp:length()
  to_lamp = to_lamp:unit()

  local light = 0.1
  local facing = normal:dot(to_lamp)
  if facing > 0 then
    local blocker, where = closest(point + normal * 1e-4, to_lamp)
    if not blocker or where > distance then light = light + 0.9 * facing end
  end
  local value = light * shape:shade_at(point)
  if shape.shine > 0 and depth < 4 then
    local reflected = trace(point + normal * 1e-4, direction:mirror(normal), depth + 1)
    value = value * (1 - shape.shine) + reflected * shape.shine
  end
  return value
end

local eye = vec(0, 1.8, -3)
local image, total = {}, 0
for row = 1, height do
  local line = {}
  for column = 1, width do
    local direction = vec((column - 0.5) / width - 0.5, 0.33 - (row - 0.5) / width, 0.9):unit()
    local value = trace(eye, direction, 0)
    if value < 0 or value > 1 then error("brightness out of range") end
    line[column] = value
    total = total + value
  end
  image[row] = line
end

local checksum = 0
for _, line in ipairs(image) do
  for _, value in ipairs(line) do
    checksum = (checksum * 31 + math.floor(value * 255 + 0.5)) % 1000000007
  end
end

local INK = " .:-=+*#%@"
for r = 1, 9 do
  local chars = {}
  for c = 1, 48 do
    local value = image[math.ceil(r * height / 9)][math.ceil(c * width / 48)]
    local index = 1 + math.floor(value * 9.99)
    chars[c] = INK:sub(index, index)
  end
  print((table.concat(chars):gsub("%s+$", "")))
end
print(string.format("%d rays, mean brightness %.8f, checksum %d", rays, total / (width * height), checksum))
