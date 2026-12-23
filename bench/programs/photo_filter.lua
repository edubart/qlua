--@ numeric small=48
-- Image filter chain of a photo tool: sRGB to linear light, separable Gaussian
-- blur, bloom, back to sRGB, more saturation in HSV, and Floyd-Steinberg
-- dithering to four levels per channel.
-- Check: the blur mirrors at the edges, so it keeps the mean of the image
-- (blur=0); HSV and back gives the same colour (hsv=0); dithering keeps the mean
-- brightness (dither, less than one step of 255).
local N = tonumber(arg and arg[1]) or 530

local floor, exp, sin, abs = math.floor, math.exp, math.sin, math.abs
local max, min = math.max, math.min

local W, H = N, N

-- channels are flat arrays that start at 0, values 0..255
local function test_image()
  local r, g, b = {}, {}, {}
  for y = 0, H - 1 do
    for x = 0, W - 1 do
      local i = y * W + x
      local u, v = x / W, y / H
      r[i] = floor(255 * u)
      g[i] = floor(127.5 + 127.5 * sin(9 * v + 4 * u))
      b[i] = floor(255 * (1 - v))
      local dx, dy = u - 0.6, v - 0.4
      if dx * dx + dy * dy < 0.03 then
        r[i], g[i], b[i] = 255, 250, 220
      end
    end
  end
  return r, g, b
end

local to_linear = {}
for i = 0, 255 do
  local c = i / 255
  if c <= 0.04045 then
    to_linear[i] = c / 12.92
  else
    to_linear[i] = ((c + 0.055) / 1.055) ^ 2.4
  end
end

local function to_srgb(c)
  if c <= 0.0031308 then return 12.92 * c end
  return 1.055 * c ^ (1 / 2.4) - 0.055
end

local function gaussian(radius)
  local kernel, sum = {}, 0
  local sigma = radius / 2
  for i = -radius, radius do
    kernel[i] = exp(-i * i / (2 * sigma * sigma))
    sum = sum + kernel[i]
  end
  for i = -radius, radius do kernel[i] = kernel[i] / sum end
  return kernel
end

local function mirror(i, n)
  if i < 0 then return -i - 1 end
  if i >= n then return 2 * n - 1 - i end
  return i
end

local function blur(src, radius)
  local kernel = gaussian(radius)
  local tmp, dst = {}, {}
  for y = 0, H - 1 do
    for x = 0, W - 1 do
      local s = 0
      for k = -radius, radius do
        s = s + kernel[k] * src[y * W + mirror(x + k, W)]
      end
      tmp[y * W + x] = s
    end
  end
  for y = 0, H - 1 do
    for x = 0, W - 1 do
      local s = 0
      for k = -radius, radius do
        s = s + kernel[k] * tmp[mirror(y + k, H) * W + x]
      end
      dst[y * W + x] = s
    end
  end
  return dst
end

local function rgb_to_hsv(r, g, b)
  local hi, lo = max(r, g, b), min(r, g, b)
  local d = hi - lo
  if d == 0 then return 0, 0, hi end
  local h
  if hi == r then
    h = ((g - b) / d) % 6
  elseif hi == g then
    h = (b - r) / d + 2
  else
    h = (r - g) / d + 4
  end
  return h, d / hi, hi
end

local function hsv_to_rgb(h, s, v)
  local sector = floor(h) % 6
  local f = h - floor(h)
  local p, q, t = v * (1 - s), v * (1 - s * f), v * (1 - s * (1 - f))
  if sector == 0 then return v, t, p end
  if sector == 1 then return q, v, p end
  if sector == 2 then return p, v, t end
  if sector == 3 then return p, q, v end
  if sector == 4 then return t, p, v end
  return v, p, q
end

local function dither(c, levels)
  for y = 0, H - 1 do
    for x = 0, W - 1 do
      local i = y * W + x
      local old = c[i]
      local new = min(max(floor(old * (levels - 1) + 0.5), 0), levels - 1) / (levels - 1)
      local e = old - new
      c[i] = new
      if x + 1 < W then c[i + 1] = c[i + 1] + e * 7 / 16 end
      if y + 1 < H then
        if x > 0 then c[i + W - 1] = c[i + W - 1] + e * 3 / 16 end
        c[i + W] = c[i + W] + e * 5 / 16
        if x + 1 < W then c[i + W + 1] = c[i + W + 1] + e / 16 end
      end
    end
  end
end

local function mean(c)
  local s = 0
  for i = 0, W * H - 1 do s = s + c[i] end
  return s / (W * H)
end

local channels = { test_image() }
local blur_error, dither_error, hsv_error = 0, 0, 0
for n, c in ipairs(channels) do
  local lin = {}
  for i = 0, W * H - 1 do lin[i] = to_linear[c[i]] end
  local soft = blur(lin, 4)
  blur_error = max(blur_error, abs(mean(soft) - mean(lin)))
  for i = 0, W * H - 1 do
    lin[i] = to_srgb(min(1, 0.8 * lin[i] + 0.3 * soft[i]))
  end
  channels[n] = lin
end

local r, g, b = channels[1], channels[2], channels[3]
for i = 0, W * H - 1 do
  local h, s, v = rgb_to_hsv(r[i], g[i], b[i])
  local r2, g2, b2 = hsv_to_rgb(h, s, v)
  hsv_error = max(hsv_error, abs(r2 - r[i]), abs(g2 - g[i]), abs(b2 - b[i]))
  r[i], g[i], b[i] = hsv_to_rgb(h, min(1, s * 1.1), v)
end

local means = {}
for n, c in ipairs(channels) do
  means[n] = mean(c)
  dither(c, 4)
  dither_error = max(dither_error, 255 * abs(mean(c) - means[n]))
end
print(string.format("photo_filter r=%.8f g=%.8f b=%.8f blur=%.9f hsv=%.9f dither=%.4f",
  means[1], means[2], means[3], blur_error, hsv_error, dither_error))
