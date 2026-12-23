--@ numeric small=1
-- Finds bright blobs in a noisy grey-scale picture: Gaussian blur, Sobel edge
-- strength, Otsu threshold and labelling.  Pixels are row by row in one array.

local floor, sqrt, exp = math.floor, math.sqrt, math.exp

local function newImage(width, height, fill)
  local image = { width = width, height = height }
  for i = 1, width * height do image[i] = fill end
  return image
end

local function gaussian(sigma)
  local radius = math.ceil(sigma * 2.5)
  local weights, sum = {}, 0
  for i = -radius, radius do
    local w = exp(-i * i / (2 * sigma * sigma))
    weights[i] = w
    sum = sum + w
  end
  for i = -radius, radius do weights[i] = weights[i] / sum end
  return weights, radius
end

-- Separable blur: rows into a scratch image, then columns; borders repeat
local function blur(image, sigma)
  local width, height = image.width, image.height
  local weights, radius = gaussian(sigma)
  local scratch = newImage(width, height, 0)
  local out = newImage(width, height, 0)
  for y = 0, height - 1 do
    local row = y * width + 1
    for x = 0, width - 1 do
      local sum = 0
      for k = -radius, radius do
        local xx = x + k
        if xx < 0 then xx = 0 elseif xx >= width then xx = width - 1 end
        sum = sum + weights[k] * image[row + xx]
      end
      scratch[row + x] = sum
    end
  end
  for y = 0, height - 1 do
    for x = 1, width do
      local sum = 0
      for k = -radius, radius do
        local yy = y + k
        if yy < 0 then yy = 0 elseif yy >= height then yy = height - 1 end
        sum = sum + weights[k] * scratch[yy * width + x]
      end
      out[y * width + x] = sum
    end
  end
  return out
end

local function sobel(image)
  local width, height = image.width, image.height
  local out = newImage(width, height, 0)
  for y = 1, height - 2 do
    for x = 2, width - 1 do
      local i = y * width + x
      local nw, n, ne = image[i - width - 1], image[i - width], image[i - width + 1]
      local w, e = image[i - 1], image[i + 1]
      local sw, s, se = image[i + width - 1], image[i + width], image[i + width + 1]
      local gx = ne + 2 * e + se - nw - 2 * w - sw
      local gy = sw + 2 * s + se - nw - 2 * n - ne
      out[i] = sqrt(gx * gx + gy * gy)
    end
  end
  return out
end

local function histogram(image)
  local bins = {}
  for level = 0, 255 do bins[level] = 0 end
  for i = 1, #image do
    local level = floor(image[i] + 0.5)
    if level < 0 then level = 0 elseif level > 255 then level = 255 end
    bins[level] = bins[level] + 1
  end
  return bins
end

-- Otsu's method: the threshold with the largest variance between classes
local function otsu(bins, total)
  local sum = 0
  for level = 0, 255 do sum = sum + level * bins[level] end
  local best, threshold = -1, 0
  local below, belowSum = 0, 0
  for level = 0, 255 do
    below = below + bins[level]
    belowSum = belowSum + level * bins[level]
    local above = total - below
    if below > 0 and above > 0 then
      local difference = belowSum / below - (sum - belowSum) / above
      local variance = below * above * difference * difference
      if variance > best then best, threshold = variance, level end
    end
  end
  return threshold
end

-- Flood fill with an explicit stack; returns the blobs in scan order
local function findBlobs(image, threshold, minimum)
  local width, height = image.width, image.height
  local seen, blobs = {}, {}
  for start = 1, width * height do
    if image[start] > threshold and not seen[start] then
      local area, sx, sy = 0, 0, 0
      local stack, top = { start }, 1
      seen[start] = true
      local function visit(i)
        if image[i] > threshold and not seen[i] then
          seen[i] = true
          top = top + 1
          stack[top] = i
        end
      end
      while top > 0 do
        local i = stack[top]
        top = top - 1
        local x = (i - 1) % width
        local y = (i - 1 - x) / width
        area, sx, sy = area + 1, sx + x, sy + y
        if x > 0 then visit(i - 1) end
        if x < width - 1 then visit(i + 1) end
        if y > 0 then visit(i - width) end
        if y < height - 1 then visit(i + width) end
      end
      if area >= minimum then
        blobs[#blobs + 1] = { area = area, x = sx / area, y = sy / area }
      end
    end
  end
  return blobs
end

-- Round spots on a gradient, with noise
local function makePicture(width, height, spots, seed)
  local function random()
    seed = seed * 16807 % 2147483647
    return seed / 2147483647
  end
  local image = newImage(width, height, 0)
  for y = 0, height - 1 do
    for x = 1, width do image[y * width + x] = 30 + 40 * x / width + 50 * random() end
  end
  for _ = 1, spots do
    local cx, cy, r = floor(random() * width), floor(random() * height), 4 + floor(random() * 8)
    for y = math.max(0, cy - r), math.min(height - 1, cy + r) do
      for x = math.max(1, cx - r), math.min(width, cx + r) do
        local d2 = (x - cx) ^ 2 + (y - cy) ^ 2
        if d2 <= r * r then
          local i = y * width + x
          image[i] = math.min(255, image[i] + 130 * (1 - d2 / (2 * r * r)))
        end
      end
    end
  end
  return image
end

local N = tonumber(arg and arg[1]) or 45
local count, area, edges, position, thresholds = 0, 0, 0, 0, 0
for frame = 1, N do
  local smooth = blur(makePicture(200, 150, 25, frame * 1000 + 7), 1.6)
  local threshold = otsu(histogram(smooth), #smooth)
  thresholds = thresholds + threshold
  for _, blob in ipairs(findBlobs(smooth, threshold, 12)) do
    count = count + 1
    area = area + blob.area
    position = position + blob.x * 0.5 + blob.y
  end
  local gradient = sobel(smooth)
  for i = 1, #gradient do edges = edges + gradient[i] end
end
print(string.format("imagefilter frames=%d blobs=%d area=%d threshold=%d position=%.4f edges=%.4f",
  N, count, area, thresholds, position, edges))
