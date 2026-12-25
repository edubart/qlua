--@ numeric small=46
-- Cleans a synthetic ECG trace with chained biquad filters, finds the beats
-- with an adaptive threshold and reports heart-rate variability.

local seconds = tonumber(arg and arg[1]) or 2300
local RATE = 250

local lcg = { state = 777 }
function lcg:next()
  self.state = (self.state * 48271) % 2147483647
  return self.state / 2147483647
end

local function bump(x, centre, width, height)
  local d = (x - centre) / width
  if d > 5 or d < -5 then return 0 end
  return height * math.exp(-0.5 * d * d)
end

local function synthesize(n)
  local samples, truth = {}, 0
  local phase, period = 0, 0.8
  for i = 1, n do
    local t = i / RATE
    phase = phase + 1 / (RATE * period)
    if phase >= 1 then
      phase = phase - 1
      truth = truth + 1
      period = 0.8 + 0.08 * math.sin(0.6 * t) + 0.04 * (lcg:next() - 0.5)
    end
    local v = bump(phase, 0.20, 0.025, 0.15) + bump(phase, 0.37, 0.008, -0.12)
      + bump(phase, 0.40, 0.011, 1.1) + bump(phase, 0.43, 0.009, -0.25)
      + bump(phase, 0.65, 0.05, 0.3)
    v = v + 0.35 * math.sin(2 * math.pi * 0.25 * t)
    v = v + 0.10 * math.sin(2 * math.pi * 50 * t)
    samples[i] = v + 0.06 * (lcg:next() - 0.5)
  end
  return samples, truth
end

local Biquad = {}
Biquad.__index = Biquad

local function biquad(b0, b1, b2, a0, a1, a2)
  return setmetatable({
    b0 = b0 / a0, b1 = b1 / a0, b2 = b2 / a0, a1 = a1 / a0, a2 = a2 / a0,
    z1 = 0, z2 = 0,
  }, Biquad)
end

function Biquad:process(x)
  local y = self.b0 * x + self.z1
  self.z1 = self.b1 * x - self.a1 * y + self.z2
  self.z2 = self.b2 * x - self.a2 * y
  return y
end

local function lowpass(freq, q)
  local w = 2 * math.pi * freq / RATE
  local c, alpha = math.cos(w), math.sin(w) / (2 * q)
  return biquad((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + alpha, -2 * c, 1 - alpha)
end

local function highpass(freq, q)
  local w = 2 * math.pi * freq / RATE
  local c, alpha = math.cos(w), math.sin(w) / (2 * q)
  return biquad((1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + alpha, -2 * c, 1 - alpha)
end

local function notch(freq, q)
  local w = 2 * math.pi * freq / RATE
  local c, alpha = math.cos(w), math.sin(w) / (2 * q)
  return biquad(1, -2 * c, 1, 1 + alpha, -2 * c, 1 - alpha)
end

local function runChain(chain, input)
  local out = {}
  for i = 1, #input do
    local v = input[i]
    for _, stage in ipairs(chain) do v = stage:process(v) end
    out[i] = v
  end
  return out
end

local function movingEnergy(x, width)
  local ring, pos, sum, out = {}, 1, 0, {}
  for i = 1, width do ring[i] = 0 end
  for i = 2, #x do
    local d = x[i] - x[i - 1]
    local e = d * d
    sum = sum + e - ring[pos]
    ring[pos] = e
    pos = pos % width + 1
    out[i - 1] = sum / width
  end
  return out
end

local function detectBeats(energy)
  local beats = {}
  local signal, noise = 0, 0
  for i = 1, 2 * RATE do signal = math.max(signal, energy[i] or 0) end
  local last = -RATE
  for i = 2, #energy - 1 do
    local e = energy[i]
    if e >= energy[i - 1] and e > energy[i + 1] then
      local threshold = noise + 0.3 * (signal - noise)
      if e > threshold and i - last > 0.3 * RATE then
        beats[#beats + 1] = i
        last = i
        signal = 0.875 * signal + 0.125 * e
      else
        noise = 0.875 * noise + 0.125 * math.min(e, threshold)
      end
    end
  end
  return beats
end

local function variability(beats)
  local rr = {}
  for i = 2, #beats do rr[i - 1] = (beats[i] - beats[i - 1]) * 1000 / RATE end
  local mean, sq, diff = 0, 0, 0
  for _, v in ipairs(rr) do mean = mean + v / #rr end
  for i, v in ipairs(rr) do
    sq = sq + (v - mean) ^ 2
    if i > 1 then diff = diff + (v - rr[i - 1]) ^ 2 end
  end
  return mean, math.sqrt(sq / (#rr - 1)), math.sqrt(diff / (#rr - 1))
end

local raw, truth = synthesize(seconds * RATE)
local clean = runChain({ highpass(0.7, 0.707), notch(50, 8), lowpass(35, 0.707), lowpass(40, 0.6) }, raw)
local beats = detectBeats(movingEnergy(clean, 24))
local mean, sdnn, rmssd = variability(beats)

local power, posSum = 0, 0
for _, v in ipairs(clean) do power = power + v * v end
for _, b in ipairs(beats) do posSum = (posSum * 31 + b) % 1000003 end
print(string.format("generated %d beats, detected %d", truth, #beats))
print(string.format("rate %.3f bpm  sdnn %.4f ms  rmssd %.4f ms", 60000 / mean, sdnn, rmssd))
print(string.format("checksum %.6f %d", power, posSum))
