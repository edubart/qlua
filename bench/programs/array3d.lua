--@ numeric small=14
-- A 3-D volume in one flat table, behind a class whose methods check their
-- bounds, as in LuaJIT's benchmark 'array3d'.  An iterator visits all points
-- to fill it; then it is smoothed along each axis and projected.

local floor = math.floor

local Volume = {}
Volume.__index = Volume

function Volume.new(nx, ny, nz)
  return setmetatable({ nx = nx, ny = ny, nz = nz, data = {}, max = 0 }, Volume)
end

function Volume:set(x, y, z, value)
  assert(x >= 0 and x < self.nx, "x out of range")
  assert(y >= 0 and y < self.ny, "y out of range")
  assert(z >= 0 and z < self.nz, "z out of range")
  if value > self.max then self.max = value end
  self.data[(z * self.ny + y) * self.nx + x + 1] = value
end

function Volume:get(x, y, z)
  assert(x >= 0 and x < self.nx, "x out of range")
  assert(y >= 0 and y < self.ny, "y out of range")
  assert(z >= 0 and z < self.nz, "z out of range")
  return self.data[(z * self.ny + y) * self.nx + x + 1]
end

-- for x, y, z in volume:points() do ... end
function Volume:points()
  local y, z = 0, 0
  return function(self, x)
    x = x + 1
    if x >= self.nx then
      x = 0
      y = y + 1
      if y >= self.ny then
        y = 0
        z = z + 1
        if z >= self.nz then return nil end
      end
    end
    return x, y, z
  end, self, -1
end

-- the mean of each point and its two neighbours, 'stride' apart in the table
local function smooth(src, dst, stride)
  local a, b = src.data, dst.data
  local n = src.nx * src.ny * src.nz
  for i = 1, n do
    local before, after = i - stride, i + stride
    if before < 1 then before = i end
    if after > n then after = i end
    b[i] = (a[before] + 2 * a[i] + a[after]) * 0.25
  end
end

local function project(v)   -- along z
  local sum = 0
  for y = 0, v.ny - 1 do
    for x = 0, v.nx - 1 do
      local top = 0
      for z = 0, v.nz - 1 do
        local p = v:get(x, y, z)
        if p > top then top = p end
      end
      sum = sum + top * (x + 1)
    end
  end
  return sum
end

local N = tonumber(arg and arg[1]) or 80   -- the volume has N^3 points
local v, w = Volume.new(N, N, N), Volume.new(N, N, N)
local sum = 0
for round = 1, 5 do
  for x, y, z in v:points() do
    v:set(x, y, z, (x * x + 3 * y * z + round * z) % 251)
  end
  smooth(v, w, 1)
  smooth(w, v, N)
  smooth(v, w, N * N)
  sum = sum + project(w)
end
print(string.format("array3d %.6f %d %.6f", sum, v.max, w.data[floor(N * N * N / 2)]))
