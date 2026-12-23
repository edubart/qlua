--@ other small=40
-- A tiny ray tracer. Vectors are objects with a metatable providing
-- arithmetic metamethods (__add, __sub, __mul, __unm) and methods (dot,
-- length, normalized). The scene has spheres and a ground plane, one point
-- light with shadows, and one level of reflection. The image is reduced to
-- a checksum of quantized pixel values.

local N = tonumber(arg and arg[1]) or 375

local sqrt, floor = math.sqrt, math.floor

local Vec = {}
Vec.__index = Vec

local function vec(x, y, z)
  return setmetatable({ x = x, y = y, z = z }, Vec)
end

function Vec.__add(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
function Vec.__sub(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
function Vec.__unm(a) return vec(-a.x, -a.y, -a.z) end
function Vec.__mul(a, b)
  if type(a) == "number" then
    return vec(a * b.x, a * b.y, a * b.z)
  elseif type(b) == "number" then
    return vec(a.x * b, a.y * b, a.z * b)
  end
  return vec(a.x * b.x, a.y * b.y, a.z * b.z) -- component-wise (colors)
end
function Vec:dot(b) return self.x * b.x + self.y * b.y + self.z * b.z end
function Vec:length() return sqrt(self:dot(self)) end
function Vec:normalized() return self * (1 / self:length()) end

local Sphere = {}
Sphere.__index = Sphere

local function sphere(center, radius, color, reflect)
  return setmetatable({ center = center, radius = radius, color = color,
                        reflect = reflect }, Sphere)
end

-- Returns the distance along the ray to the nearest hit, or nil.
function Sphere:intersect(origin, dir)
  local oc = origin - self.center
  local b = oc:dot(dir)
  local c = oc:dot(oc) - self.radius * self.radius
  local disc = b * b - c
  if disc < 0 then return nil end
  local s = sqrt(disc)
  local t = -b - s
  if t > 1e-4 then return t end
  t = -b + s
  if t > 1e-4 then return t end
  return nil
end

function Sphere:normal_at(p)
  return (p - self.center):normalized()
end

local Plane = {}
Plane.__index = Plane

local function plane(point, normal, color, reflect)
  return setmetatable({ point = point, normal = normal, color = color,
                        reflect = reflect }, Plane)
end

function Plane:intersect(origin, dir)
  local denom = self.normal:dot(dir)
  if math.abs(denom) < 1e-9 then return nil end
  local t = (self.point - origin):dot(self.normal) / denom
  if t > 1e-4 then return t end
  return nil
end

function Plane:normal_at(p)
  return self.normal
end

function Plane:color_at(p)
  local check = (floor(p.x) + floor(p.z)) % 2
  if check == 0 then return self.color end
  return self.color * 0.3
end

function Sphere:color_at(p)
  return self.color
end

local scene = {
  plane(vec(0, -1, 0), vec(0, 1, 0), vec(0.9, 0.9, 0.9), 0.2),
  sphere(vec(0, 0, 4), 1, vec(1.0, 0.2, 0.2), 0.3),
  sphere(vec(-2, 0.5, 5), 1.5, vec(0.2, 1.0, 0.2), 0.5),
  sphere(vec(2, -0.25, 3.5), 0.75, vec(0.2, 0.3, 1.0), 0.1),
  sphere(vec(0.5, -0.7, 2.5), 0.3, vec(1.0, 1.0, 0.2), 0.0),
}
local light = vec(-3, 5, -2)
local ambient = 0.1
local background = vec(0.1, 0.15, 0.3)

local function nearest(origin, dir)
  local best_t, best_obj = math.huge, nil
  for i = 1, #scene do
    local obj = scene[i]
    local t = obj:intersect(origin, dir)
    if t and t < best_t then
      best_t, best_obj = t, obj
    end
  end
  return best_obj, best_t
end

local function trace(origin, dir, depth)
  local obj, t = nearest(origin, dir)
  if not obj then return background end
  local p = origin + dir * t
  local n = obj:normal_at(p)
  local base = obj:color_at(p)

  local to_light = light - p
  local light_dist = to_light:length()
  local l = to_light * (1 / light_dist)
  local diffuse = 0
  local shadow_obj, shadow_t = nearest(p, l)
  if not shadow_obj or shadow_t > light_dist then
    diffuse = math.max(0, n:dot(l))
  end
  local color = base * (ambient + (1 - ambient) * diffuse)

  if depth < 2 and obj.reflect > 0 then
    local r = dir - n * (2 * dir:dot(n))
    color = color * (1 - obj.reflect) + trace(p, r, depth + 1) * obj.reflect
  end
  return color
end

local function clamp(v)
  if v < 0 then return 0 elseif v > 1 then return 1 end
  return v
end

-- Sanity checks on the vector algebra and a known intersection.
do
  local a, b = vec(1, 2, 3), vec(4, 5, 6)
  local s = (a + b) * 2 - -a
  if s.x ~= 11 or s.y ~= 16 or s.z ~= 21 or a:dot(b) ~= 32 then
    error("vector algebra")
  end
  local t = scene[2]:intersect(vec(0, 0, 0), vec(0, 0, 1))
  if t ~= 3 then error("sphere intersection") end
end

local width, height = N, floor(N * 3 / 4)
local eye = vec(0, 0.3, -1)
local checksum, lit = 0, 0
for y = 0, height - 1 do
  for x = 0, width - 1 do
    local px = (x + 0.5) / width * 2 - 1
    local py = 1 - (y + 0.5) / height * 2
    local dir = vec(px * 4 / 3, py, 1.5):normalized()
    local c = trace(eye, dir, 0)
    local r = floor(clamp(c.x) * 255 + 0.5)
    local g = floor(clamp(c.y) * 255 + 0.5)
    local b = floor(clamp(c.z) * 255 + 0.5)
    if r + g + b > 300 then lit = lit + 1 end
    checksum = (checksum * 31 + r * 65536 + g * 256 + b) % 1000000007
  end
end

print(string.format("raytrace %dx%d lit=%d checksum=%d", width, height, lit, checksum))
