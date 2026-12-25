--@ numeric small=1
-- Software renderer: transforms two meshes, rasterises their triangles with a
-- depth buffer and Gouraud lighting, and prints a histogram of the image.

local frames = tonumber(arg and arg[1]) or 60
local W, H = 160, 120
local floor, min, max = math.floor, math.min, math.max

---------------------------------------------------------------- vectors
local function vec(x, y, z) return { x, y, z } end
local function normalize(v)
  local l = math.sqrt(v[1] * v[1] + v[2] * v[2] + v[3] * v[3])
  return vec(v[1] / l, v[2] / l, v[3] / l)
end

local function matmul(a, b)
  local r = {}
  for i = 1, 4 do
    r[i] = {}
    for j = 1, 4 do
      local s = 0
      for k = 1, 4 do s = s + a[i][k] * b[k][j] end
      r[i][j] = s
    end
  end
  return r
end

local function rotation(ax, ay)
  local ca, sa, cb, sb = math.cos(ax), math.sin(ax), math.cos(ay), math.sin(ay)
  local rx = { { 1, 0, 0, 0 }, { 0, ca, -sa, 0 }, { 0, sa, ca, 0 }, { 0, 0, 0, 1 } }
  local ry = { { cb, 0, sb, 0 }, { 0, 1, 0, 0 }, { -sb, 0, cb, 0 }, { 0, 0, 0, 1 } }
  return matmul(ry, rx)
end

local function translation(x, y, z)
  return { { 1, 0, 0, x }, { 0, 1, 0, y }, { 0, 0, 1, z }, { 0, 0, 0, 1 } }
end

local function apply(m, v, w)
  local x, y, z = v[1], v[2], v[3]
  return vec(m[1][1] * x + m[1][2] * y + m[1][3] * z + m[1][4] * w,
    m[2][1] * x + m[2][2] * y + m[2][3] * z + m[2][4] * w,
    m[3][1] * x + m[3][2] * y + m[3][3] * z + m[3][4] * w)
end

---------------------------------------------------------------- meshes
local function gridMesh(rows, cols, surface)
  local mesh = { verts = {}, normals = {}, tris = {} }
  for r = 0, rows - 1 do
    for c = 0, cols - 1 do
      local p, n = surface(r / rows * 2 * math.pi, c / cols * 2 * math.pi)
      table.insert(mesh.verts, p)
      table.insert(mesh.normals, normalize(n))
    end
  end
  local function index(r, c) return (r % rows) * cols + (c % cols) + 1 end
  for r = 0, rows - 1 do
    for c = 0, cols - 1 do
      local a, b = index(r, c), index(r + 1, c)
      local d, e = index(r, c + 1), index(r + 1, c + 1)
      table.insert(mesh.tris, { a, b, e })
      table.insert(mesh.tris, { a, e, d })
    end
  end
  return mesh
end

local function torus(R, t)
  return function(u, v)
    local k = R + t * math.cos(v)
    return vec(k * math.cos(u), k * math.sin(u), t * math.sin(v)),
      vec(math.cos(v) * math.cos(u), math.cos(v) * math.sin(u), math.sin(v))
  end
end

---------------------------------------------------------------- raster
local screen = { color = {}, depth = {} }

function screen:clear()
  for i = 1, W * H do
    self.color[i] = 0
    self.depth[i] = 1e30
  end
end

local function edge(a, b, x, y)
  return (b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x)
end

function screen:triangle(a, b, c)
  local area = edge(a, b, c.x, c.y)
  if area <= 0 then return 0 end
  local x0, x1 = max(0, floor(min(a.x, b.x, c.x))), min(W - 1, floor(max(a.x, b.x, c.x)))
  local y0, y1 = max(0, floor(min(a.y, b.y, c.y))), min(H - 1, floor(max(a.y, b.y, c.y)))
  local drawn = 0
  for y = y0, y1 do
    for x = x0, x1 do
      local w0 = edge(b, c, x + 0.5, y + 0.5)
      local w1 = edge(c, a, x + 0.5, y + 0.5)
      local w2 = edge(a, b, x + 0.5, y + 0.5)
      if w0 >= 0 and w1 >= 0 and w2 >= 0 then
        local z = (w0 * a.z + w1 * b.z + w2 * c.z) / area
        local at = y * W + x + 1
        if z < self.depth[at] then
          self.depth[at] = z
          self.color[at] = (w0 * a.light + w1 * b.light + w2 * c.light) / area
          drawn = drawn + 1
        end
      end
    end
  end
  return drawn
end

local sun = normalize(vec(0.4, 0.7, -0.6))

local function draw(mesh, model)
  local out = {}
  for i, v in ipairs(mesh.verts) do
    local p = apply(model, v, 1)
    local n = apply(model, mesh.normals[i], 0)
    local diffuse = max(0, n[1] * sun[1] + n[2] * sun[2] + n[3] * sun[3])
    local s = 130 / p[3]
    out[i] = { x = W / 2 + p[1] * s, y = H / 2 - p[2] * s, z = p[3], light = 0.15 + 0.85 * diffuse }
  end
  local pixels = 0
  for _, t in ipairs(mesh.tris) do
    pixels = pixels + screen:triangle(out[t[1]], out[t[2]], out[t[3]])
  end
  return pixels
end

local ring = gridMesh(36, 18, torus(1.4, 0.45))
local bead = gridMesh(20, 14, torus(0.5, 0.3))
local total, sum, histogram = 0, 0, {}
for i = 1, 8 do histogram[i] = 0 end

for f = 1, frames do
  screen:clear()
  local t = f * 0.21
  total = total + draw(ring, matmul(translation(0, 0, 4), rotation(t, t * 0.7)))
  total = total + draw(bead, matmul(translation(math.cos(t), 0.3, 3.6), rotation(-t, t * 1.3)))
  for i = 1, W * H do
    local c = screen.color[i]
    if c > 0 then
      local bin = min(8, floor(c * 8) + 1)
      histogram[bin] = histogram[bin] + 1
      sum = sum + c
    end
  end
end

print(string.format("frames %d, fragments %d", frames, total))
print("histogram " .. table.concat(histogram, " "))
print(string.format("brightness %.6f", sum))
