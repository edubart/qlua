-- Low-pass filtering of a sampled signal: windowed-sinc FIR kernel applied by
-- overlap-add convolution with a radix-2 FFT.  Signals are plain arrays.

local pi, sin, cos, floor = math.pi, math.sin, math.cos, math.floor

-- Per-size tables: bit-reversed index and twiddle factors
local plans = {}

local function getPlan(n)
  local plan = plans[n]
  if plan then return plan end
  local rev, wr, wi = {}, {}, {}
  local bits, size = 0, 1
  while size < n do size, bits = size * 2, bits + 1 end
  assert(size == n, "size must be a power of two")
  for i = 0, n - 1 do
    local x, r = i, 0
    for _ = 1, bits do
      local bit = x % 2
      r = r * 2 + bit
      x = (x - bit) / 2
    end
    rev[i + 1] = floor(r) + 1
  end
  for i = 0, n / 2 - 1 do
    wr[i + 1] = cos(2 * pi * i / n)
    wi[i + 1] = -sin(2 * pi * i / n)
  end
  plan = { rev = rev, wr = wr, wi = wi }
  plans[n] = plan
  return plan
end

-- In-place transform; the inverse conjugates the twiddles and scales
local function fft(re, im, inverse)
  local n = #re
  local plan = getPlan(n)
  local rev, wr, wi = plan.rev, plan.wr, plan.wi
  for i = 1, n do
    local j = rev[i]
    if i < j then
      re[i], re[j] = re[j], re[i]
      im[i], im[j] = im[j], im[i]
    end
  end
  local half, stride = 1, floor(n / 2)
  while half < n do
    for start = 1, n, half * 2 do
      local t = 1
      for a = start, start + half - 1 do
        local b = a + half
        local cr, ci = wr[t], wi[t]
        if inverse then ci = -ci end
        local xr = re[b] * cr - im[b] * ci
        local xi = re[b] * ci + im[b] * cr
        re[b], im[b] = re[a] - xr, im[a] - xi
        re[a], im[a] = re[a] + xr, im[a] + xi
        t = t + stride
      end
    end
    half, stride = half * 2, floor(stride / 2)
  end
  if inverse then
    for i = 1, n do re[i], im[i] = re[i] / n, im[i] / n end
  end
end

-- Blackman-windowed sinc, normalized to unit gain at DC
local function lowpass(taps, cutoff)
  local kernel, sum = {}, 0
  local mid = (taps - 1) / 2
  for i = 0, taps - 1 do
    local x = i - mid
    local sinc = x == 0 and 2 * cutoff or sin(2 * pi * cutoff * x) / (pi * x)
    local window = 0.42 - 0.5 * cos(2 * pi * i / (taps - 1)) + 0.08 * cos(4 * pi * i / (taps - 1))
    kernel[i + 1] = sinc * window
    sum = sum + kernel[i + 1]
  end
  for i = 1, taps do kernel[i] = kernel[i] / sum end
  return kernel
end

local function convolve(signal, kernel, size)
  local block = size - #kernel + 1
  local kr, ki = {}, {}
  for i = 1, size do kr[i], ki[i] = kernel[i] or 0, 0 end
  fft(kr, ki)
  local out = {}
  for i = 1, #signal + #kernel - 1 do out[i] = 0 end
  for start = 0, #signal - 1, block do
    local re, im = {}, {}
    for i = 1, size do
      re[i] = i <= block and signal[start + i] or 0
      im[i] = 0
    end
    fft(re, im)
    for i = 1, size do
      re[i], im[i] = re[i] * kr[i] - im[i] * ki[i], re[i] * ki[i] + im[i] * kr[i]
    end
    fft(re, im, true)
    for i = 1, math.min(size, #out - start) do
      out[start + i] = out[start + i] + re[i]
    end
  end
  return out
end

local function rms(signal, first, last)
  local sum = 0
  for i = first, last do sum = sum + signal[i] * signal[i] end
  return math.sqrt(sum / (last - first + 1))
end

-- A 440 Hz tone with a 9 kHz whistle and some hiss, at 44.1 kHz
local function makeSignal(length)
  local signal, seed = {}, 99
  for i = 1, length do
    local t = i / 44100
    seed = seed * 16807 % 2147483647
    signal[i] = sin(2 * pi * 440 * t) + 0.5 * sin(2 * pi * 9000 * t) + 0.2 * (seed / 2147483647 - 0.5)
  end
  return signal
end

local N = tonumber(arg and arg[1]) or 120000
local signal = makeSignal(N)
local parts = {}
for _, cutoff in ipairs { 1000, 4000, 12000 } do
  local taps = 101
  local filtered = convolve(signal, lowpass(taps, cutoff / 44100), 512)
  parts[#parts + 1] = string.format("%d:%.6f", cutoff, rms(filtered, taps, N))
end
print(string.format("fftfilter in=%.6f %s", rms(signal, 1, N), table.concat(parts, " ")))
