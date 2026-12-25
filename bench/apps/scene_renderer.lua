--@ numeric small=16
-- Software renderer: builds triangle meshes (torus, sphere, tiled floor),
-- transforms them with matrices, fills the triangles with a depth buffer,
-- lights each pixel (Blinn-Phong) and writes the picture as a PPM text of
-- which it prints a checksum, some statistics and a thumbnail.
-- Usage: scene_renderer.lua [width in pixels]

local WIDTH = tonumber(arg and arg[1]) or 360

----------------------------------------------------------------- vectors

local Vec = {}
Vec.__index = Vec

local function vec(x, y, z) return setmetatable({ x = x, y = y, z = z }, Vec) end

function Vec.__add(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
function Vec.__sub(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
function Vec.__mul(a, s) return vec(a.x * s, a.y * s, a.z * s) end
function Vec:dot(b) return self.x * b.x + self.y * b.y + self.z * b.z end
function Vec:cross(b)
  return vec(self.y * b.z - self.z * b.y, self.z * b.x - self.x * b.z, self.x * b.y - self.y * b.x)
end
function Vec:unit() return self * (1 / math.sqrt(self:dot(self))) end

-- 3x4 matrices as a flat list of rows
local Mat = {}
Mat.__index = Mat

local function mat(...) return setmetatable({ ... }, Mat) end

function Mat.__mul(a, b)
  local r = {}
  for i = 0, 2 do
    for j = 1, 4 do
      local s = j == 4 and a[i * 4 + 4] or 0
      for k = 0, 2 do s = s + a[i * 4 + k + 1] * b[k * 4 + j] end
      r[i * 4 + j] = s
    end
  end
  return setmetatable(r, Mat)
end
function Mat:direction(v)
  return vec(self[1] * v.x + self[2] * v.y + self[3] * v.z,
             self[5] * v.x + self[6] * v.y + self[7] * v.z,
             self[9] * v.x + self[10] * v.y + self[11] * v.z)
end
function Mat:point(v) return self:direction(v) + vec(self[4], self[8], self[12]) end

local function translate(x, y, z) return mat(1, 0, 0, x, 0, 1, 0, y, 0, 0, 1, z) end
local function rotate_x(a)
  local c, s = math.cos(a), math.sin(a)
  return mat(1, 0, 0, 0, 0, c, -s, 0, 0, s, c, 0)
end
local function rotate_y(a)
  local c, s = math.cos(a), math.sin(a)
  return mat(c, 0, s, 0, 0, 1, 0, 0, -s, 0, c, 0)
end

------------------------------------------------------------------ meshes

-- A surface over a grid of u, v in 0..1; f returns a point and its normal.
local function surface(nu, nv, material, f)
  local mesh = { points = {}, normals = {}, triangles = {}, material = material }
  for i = 0, nu do
    for j = 0, nv do
      local p, n = f(i / nu, j / nv)
      table.insert(mesh.points, p)
      table.insert(mesh.normals, n)
    end
  end
  for i = 0, nu - 1 do
    for j = 1, nv do
      local a = i * (nv + 1) + j
      local b, c, d = a + 1, a + nv + 1, a + nv + 2
      table.insert(mesh.triangles, { a, b, c })
      table.insert(mesh.triangles, { b, d, c })
    end
  end
  return mesh
end

local function torus(R, r, nu, nv, material)
  return surface(nu, nv, material, function(u, v)
    local a, b = 2 * math.pi * u, 2 * math.pi * v
    local n = vec(math.cos(a) * math.cos(b), math.sin(b), math.sin(a) * math.cos(b))
    return vec(R * math.cos(a), 0, R * math.sin(a)) + n * r, n
  end)
end

local function sphere(r, nu, nv, material)
  return surface(nu, nv, material, function(u, v)
    local a, b = 2 * math.pi * u, math.pi * (v - 0.5)
    local n = vec(math.cos(a) * math.cos(b), math.sin(b), math.sin(a) * math.cos(b))
    return n * r, n
  end)
end

local function floor_tiles(half, n, material)
  return surface(n, n, material, function(u, v)
    return vec((2 * u - 1) * half, 0, (2 * v - 1) * half), vec(0, 1, 0)
  end)
end

---------------------------------------------------------------- renderer

local Renderer = {}
Renderer.__index = Renderer

function Renderer.new(width, height, light)
  local self = setmetatable({ width = width, height = height, focus = 1.4 * height / 2,
    light = light:unit(), depth = {}, red = {}, green = {}, blue = {}, drawn = 0 }, Renderer)
  for i = 1, width * height do
    self.depth[i] = 0        -- 1/z, so 0 is infinitely far
    self.red[i], self.green[i], self.blue[i] = 0.05, 0.07, 0.15
  end
  return self
end

function Renderer:draw(mesh, transform)
  local points, normals, sx, sy = {}, {}, {}, {}
  for i, p in ipairs(mesh.points) do
    local q = transform:point(p)
    points[i], normals[i] = q, transform:direction(mesh.normals[i])
    sx[i] = self.width / 2 + self.focus * q.x / q.z
    sy[i] = self.height / 2 - self.focus * q.y / q.z
  end
  for _, t in ipairs(mesh.triangles) do
    local a, b, c = t[1], t[2], t[3]
    local area = (sx[b] - sx[a]) * (sy[c] - sy[a]) - (sx[c] - sx[a]) * (sy[b] - sy[a])
    if area < 0 and mesh.material.two_sided then b, c, area = c, b, -area end
    if area > 1e-9 and points[a].z > 0.1 and points[b].z > 0.1 and points[c].z > 0.1 then
      self:fill(mesh, points, normals, sx, sy, a, b, c, area)
    end
  end
end

function Renderer:fill(mesh, points, normals, sx, sy, a, b, c, area)
  local x0, y0, x1, y1, x2, y2 = sx[a], sy[a], sx[b], sy[b], sx[c], sy[c]
  local left = math.max(0, math.floor(math.min(x0, x1, x2)))
  local right = math.min(self.width - 1, math.ceil(math.max(x0, x1, x2)))
  local top = math.max(0, math.floor(math.min(y0, y1, y2)))
  local bottom = math.min(self.height - 1, math.ceil(math.max(y0, y1, y2)))
  local iz0, iz1, iz2 = 1 / points[a].z, 1 / points[b].z, 1 / points[c].z
  for y = top, bottom do
    local py = y + 0.5
    for x = left, right do
      local px = x + 0.5
      local w0 = ((x1 - px) * (y2 - py) - (x2 - px) * (y1 - py)) / area
      local w1 = ((x2 - px) * (y0 - py) - (x0 - px) * (y2 - py)) / area
      local w2 = 1 - w0 - w1
      if w0 >= 0 and w1 >= 0 and w2 >= 0 then
        local iz = w0 * iz0 + w1 * iz1 + w2 * iz2
        local k = y * self.width + x + 1
        if iz > self.depth[k] then
          self.depth[k] = iz
          self.drawn = self.drawn + 1
          -- perspective correct weights
          w0, w1, w2 = w0 * iz0 / iz, w1 * iz1 / iz, w2 * iz2 / iz
          local p = points[a] * w0 + points[b] * w1 + points[c] * w2
          local n = normals[a] * w0 + normals[b] * w1 + normals[c] * w2
          local o = mesh.points[a] * w0 + mesh.points[b] * w1 + mesh.points[c] * w2
          self:shade(k, mesh.material, p, n:unit(), o)
        end
      end
    end
  end
end

-- p and n in camera space, o is the same point on the mesh itself
function Renderer:shade(k, material, p, n, o)
  local r, g, b = material.color(o)
  local diffuse = math.max(0, n:dot(self.light))
  local half = (self.light - p:unit()):unit()
  local shine = material.shine * math.max(0, n:dot(half)) ^ 32
  local l = 0.15 + 0.85 * diffuse
  self.red[k] = math.min(1, r * l + shine)
  self.green[k] = math.min(1, g * l + shine)
  self.blue[k] = math.min(1, b * l + shine)
end

function Renderer:ppm()
  local rows = { string.format("P3\n%d %d\n255", self.width, self.height) }
  local function byte(v) return math.floor(255 * math.sqrt(v) + 0.5) end
  for y = 0, self.height - 1 do
    local row = {}
    for x = 1, self.width do
      local k = y * self.width + x
      row[x] = string.format("%d %d %d", byte(self.red[k]), byte(self.green[k]), byte(self.blue[k]))
    end
    rows[#rows + 1] = table.concat(row, " ")
  end
  return table.concat(rows, "\n") .. "\n"
end

function Renderer:thumbnail(columns, lines)
  local ramp, out = " .:-=+*#%@", {}
  for j = 0, lines - 1 do
    local line = ""
    for i = 0, columns - 1 do
      local x = math.floor((i + 0.5) * self.width / columns)
      local y = math.floor((j + 0.5) * self.height / lines)
      local k = y * self.width + x + 1
      local v = 0.3 * self.red[k] + 0.6 * self.green[k] + 0.1 * self.blue[k]
      local c = 1 + math.floor(v * 9.99)
      line = line .. ramp:sub(c, c)
    end
    out[#out + 1] = line
  end
  return table.concat(out, "\n")
end

-------------------------------------------------------------------- main

local function plain(r, g, b) return function() return r, g, b end end
local light = vec(-0.5, 0.9, -0.6)

-- A sphere seen from distance d covers a disc of known radius.
do
  local r = Renderer.new(80, 80, light)
  local n = 0
  r:draw(sphere(1, 32, 16, { shine = 0, color = plain(1, 1, 1) }), translate(0, 0, 4))
  for i = 1, 80 * 80 do if r.depth[i] > 0 then n = n + 1 end end
  local radius = r.focus / math.sqrt(4 * 4 - 1)
  local share = n / (math.pi * radius * radius)
  if math.abs(share - 1) > 0.03 then error("sphere covers " .. share .. " of its disc") end
  -- and its nearest point is at distance 3
  if math.abs(1 / r.depth[40 * 80 + 41] - 3) > 0.02 then error("wrong side of the sphere") end
end

local height = math.floor(WIDTH * 3 / 4)
local camera = rotate_x(-0.38) * translate(0, -2.6, 7)
local scene = Renderer.new(WIDTH, height, camera:direction(light))

-- small pictures get by with coarser meshes
local function detail(n) return math.max(6, math.floor(n * math.min(1, WIDTH / 300))) end

local tiles = {
  shine = 0.1, two_sided = true,
  color = function(p)
    local odd = (math.floor(p.x) + math.floor(p.z)) % 2 == 1
    if odd then return 0.85, 0.85, 0.8 end
    return 0.25, 0.3, 0.3
  end,
}
scene:draw(floor_tiles(6, 12, tiles), camera)
scene:draw(torus(1.5, 0.5, detail(48), detail(24), { shine = 0.6, color = plain(0.9, 0.35, 0.1) }),
  camera * translate(-0.6, 1.5, 0) * rotate_y(0.4) * rotate_x(1.1))
for i = 0, 5 do
  local a = i * math.pi / 3
  scene:draw(sphere(0.55, detail(24), detail(12), { shine = 0.9, color = plain(0.2 + 0.1 * i, 0.5, 0.9 - 0.1 * i) }),
    camera * translate(3 * math.cos(a), 0.55, 3 * math.sin(a)))
end

local ppm = scene:ppm()
local sum, light_sum, covered = 0, 0, 0
for i = 1, #ppm do sum = (sum * 31 + ppm:byte(i)) % 1000000007 end
for i = 1, WIDTH * height do
  light_sum = light_sum + scene.green[i]
  if scene.depth[i] > 0 then covered = covered + 1 end
end
print(string.format("%d x %d, %d pixels drawn, %d covered, mean green %.6f", WIDTH, height,
  scene.drawn, covered, light_sum / (WIDTH * height)))
print(string.format("ppm: %d bytes, checksum %d", #ppm, sum))
print(scene:thumbnail(40, 8))
