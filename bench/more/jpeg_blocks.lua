--@ numeric small=4
-- Lossy image coding as in baseline JPEG: 8x8 DCT, quantisation, zigzag and
-- run-length symbols, then decoding again to measure the error (PSNR).
local blocksAcross = tonumber(arg and arg[1]) or 56

local floor, cos, pi, sqrt, log = math.floor, math.cos, math.pi, math.sqrt, math.log

local Q = {
  16, 11, 10, 16, 24, 40, 51, 61,
  12, 12, 14, 19, 26, 58, 60, 55,
  14, 13, 16, 24, 40, 57, 69, 56,
  14, 17, 22, 29, 51, 87, 80, 62,
  18, 22, 37, 56, 68, 109, 103, 77,
  24, 35, 55, 64, 81, 104, 113, 92,
  49, 64, 78, 87, 103, 121, 120, 101,
  72, 92, 95, 98, 112, 100, 103, 99,
}

local basis = {}
for u = 0, 7 do
  local scale = u == 0 and sqrt(1 / 8) or sqrt(2 / 8)
  for x = 0, 7 do
    basis[u * 8 + x + 1] = scale * cos((2 * x + 1) * u * pi / 16)
  end
end

local zigzag = {}
do
  local r, c, up = 0, 0, true
  for i = 1, 64 do
    zigzag[i] = r * 8 + c + 1
    if up then
      if c == 7 then r = r + 1; up = false
      elseif r == 0 then c = c + 1; up = false
      else r, c = r - 1, c + 1 end
    else
      if r == 7 then c = c + 1; up = true
      elseif c == 0 then r = r + 1; up = true
      else r, c = r + 1, c - 1 end
    end
  end
end

local function makeImage(w, h)
  local img, s = {}, 7
  for y = 0, h - 1 do
    for x = 0, w - 1 do
      s = s * 16807 % 2147483647
      local v = 128 + 60 * math.sin(x / 17) * cos(y / 23)
        + 40 * ((floor(x / 40) + floor(y / 40)) % 2 - 0.5)
        + (s % 17 - 8)
      v = floor(v + 0.5)
      img[y * w + x + 1] = v < 0 and 0 or v > 255 and 255 or v
    end
  end
  return img
end

-- one pass of the separable transform: rows of src into columns of dst
local function forward(src, dst)
  for r = 0, 7 do
    for u = 0, 7 do
      local sum = 0.0
      for x = 0, 7 do sum = sum + basis[u * 8 + x + 1] * src[r * 8 + x + 1] end
      dst[u * 8 + r + 1] = sum
    end
  end
end

local function inverse(src, dst)
  for r = 0, 7 do
    for x = 0, 7 do
      local sum = 0.0
      for u = 0, 7 do sum = sum + basis[u * 8 + x + 1] * src[r * 8 + u + 1] end
      dst[x * 8 + r + 1] = sum
    end
  end
end

local function bitLength(v)
  local n = 0
  v = math.abs(v)
  while v > 0 do v = floor(v / 2); n = n + 1 end
  return n
end

local function code(img, w, h, quality)
  local scale = quality < 50 and 5000 / quality or 200 - 2 * quality
  local q = {}
  for i = 1, 64 do
    q[i] = math.max(1, math.min(255, floor((Q[i] * scale + 50) / 100)))
  end
  local block, tmp, coef = {}, {}, {}
  local bits, symbols, zeros, sqerr, lastDC, hash = 0, 0, 0, 0, 0, 0
  for by = 0, h - 8, 8 do
    for bx = 0, w - 8, 8 do
      for y = 0, 7 do
        for x = 0, 7 do
          block[y * 8 + x + 1] = img[(by + y) * w + bx + x + 1] - 128
        end
      end
      forward(block, tmp)
      forward(tmp, coef)
      for i = 1, 64 do
        local v = floor(coef[i] / q[i] + 0.5)
        coef[i] = v
        if v == 0 then zeros = zeros + 1 end
      end

      local diff = coef[1] - lastDC
      lastDC = coef[1]
      bits = bits + 4 + bitLength(diff)
      hash = (hash * 31 + diff + 4096) % 1000000007
      local run = 0
      for i = 2, 64 do
        local v = coef[zigzag[i]]
        if v == 0 then
          run = run + 1
        else
          while run > 15 do bits = bits + 11; symbols = symbols + 1; run = run - 16 end
          bits = bits + 6 + bitLength(v)
          symbols = symbols + 1
          hash = (hash * 31 + run * 4096 + v + 2048) % 1000000007
          run = 0
        end
      end
      if run > 0 then bits = bits + 4; symbols = symbols + 1 end

      for i = 1, 64 do coef[i] = coef[i] * q[i] end
      inverse(coef, tmp)
      inverse(tmp, block)
      for y = 0, 7 do
        for x = 0, 7 do
          local p = floor(block[y * 8 + x + 1] + 128.5)
          if p < 0 then p = 0 elseif p > 255 then p = 255 end
          local e = p - img[(by + y) * w + bx + x + 1]
          sqerr = sqerr + e * e
        end
      end
    end
  end
  local psnr = 10 * log(255 * 255 / (sqerr / (w * h))) / log(10)
  return bits, symbols, zeros, psnr, hash
end

local size = blocksAcross * 8
local img = makeImage(size, size)
local lastBits, lastPsnr = 0, 0
for _, quality in ipairs({ 25, 50, 90 }) do
  local bits, symbols, zeros, psnr, hash = code(img, size, size, quality)
  if bits < lastBits or psnr < lastPsnr then error("quality is not monotone") end
  lastBits, lastPsnr = bits, psnr
  print(string.format("q%d bits %d symbols %d zeros %d psnr %.4f hash %d",
    quality, bits, symbols, zeros, psnr, hash))
end
