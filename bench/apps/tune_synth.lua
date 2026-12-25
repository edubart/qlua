--@ numeric small=1
-- A small synthesizer: reads a tune in a text notation, plays it with a few
-- instruments (oscillators, envelopes, filters built from closures), adds
-- echo and reverb, and makes a 16-bit stereo WAV file in memory.
-- Notation: name[#]octave:beats, r:beats is a rest, | separates bars.
-- Usage: tune_synth.lua [beats]

local BEATS = tonumber(arg and arg[1]) or 32
local BARS = math.ceil(BEATS / 4)
local RATE = 22050
local BEAT = 60 / 168
local TWO_PI = 2 * math.pi
local sin, floor = math.sin, math.floor

local verses = {
  lead = {
    "a4:1 c5:.5 e5:.5 d5:1 c5:1", "b4:1.5 c5:.5 d5:1 r:1", "c5:.5 b4:.5 a4:1 g#4:1 b4:1",
    "a4:3 r:1", "f5:1 e5:.5 d5:.5 c5:1 a4:1", "g4:1 b4:1 d5:1 f5:1", "e5:2 c5:1 g4:1", "g#4:2 b4:1 e5:1",
  },
  bass = {
    "a2:1 a2:1 e2:1 a2:1", "g2:1 g2:1 d2:1 g2:1", "e2:1 e2:1 g#2:1 e2:1", "a2:2 e2:1 a2:1",
    "f2:1 f2:1 c3:1 f2:1", "g2:1 g2:1 b2:1 g2:1", "c3:2 g2:2", "e2:1 e2:1 e2:1 g#2:1",
  },
  drums = { "k:1 h:.5 h:.5 s:1 h:1", "k:.5 k:.5 h:1 s:1 h:.5 h:.5" },
}

------------------------------------------------------------------- score

local semitone = { c = -9, d = -7, e = -5, f = -4, g = -2, a = 0, b = 2 }

local function frequency(name, sharp, octave)
  local n = semitone[name] + (sharp == "#" and 1 or 0) + 12 * (tonumber(octave) - 4)
  return 440 * 2 ^ (n / 12)
end

local function parse(text)
  local events, bar = {}, 0
  for part in text:gmatch("[^|]+") do
    local beat = 0
    for word in part:gmatch("%S+") do
      local what, beats = word:match("^([^:]+):([%d.]+)$")
      if not what then error("bad note: " .. word) end
      beats = tonumber(beats)
      local name, sharp, octave = what:match("^(%a)(#?)(%d)$")
      if what ~= "r" then
        events[#events + 1] = {
          start = (bar * 4 + beat) * BEAT, length = beats * BEAT, what = what,
          freq = name and frequency(name, sharp, octave),
        }
      end
      beat = beat + beats
    end
    if beat ~= 4 then error("bar " .. (bar + 1) .. " has " .. beat .. " beats") end
    bar = bar + 1
  end
  return events
end

local function arrange(lines, bars)
  local t = {}
  for i = 1, bars do t[i] = lines[(i - 1) % #lines + 1] end
  return table.concat(t, " | ")
end

---------------------------------------------------------- building blocks
-- each returns a function that gives the next sample

local function sine(freq)
  local phase, step = 0, TWO_PI * freq / RATE
  return function(bend)
    phase = phase + step * (bend or 1)
    if phase > TWO_PI then phase = phase - TWO_PI end
    return sin(phase)
  end
end

-- sawtooth with its corner smoothed (PolyBLEP)
local function saw(freq)
  local phase, step = 0, freq / RATE
  return function()
    phase = phase + step
    if phase >= 1 then phase = phase - 1 end
    local v = 2 * phase - 1
    if phase < step then
      local t = phase / step
      v = v - (t + t - t * t - 1)
    elseif phase > 1 - step then
      local t = (phase - 1) / step
      v = v - (t * t + t + t + 1)
    end
    return v
  end
end

local function noise(seed)
  return function()
    seed = seed * 16807 % 2147483647
    return seed / 1073741823.5 - 1
  end
end

local function adsr(attack, decay, sustain, release, length)
  local t, dt = 0, 1 / RATE
  return function()
    t = t + dt
    if t < attack then return t / attack end
    local level = sustain
    if t < attack + decay then level = 1 - (1 - sustain) * (t - attack) / decay end
    if t > length then level = level * math.max(0, 1 - (t - length) / release) end
    return level
  end
end

-- resonant low-pass filter (state variable)
local function lowpass(damping)
  local low, band = 0, 0
  return function(x, cutoff)
    local f = 2 * sin(math.pi * cutoff / RATE)
    low = low + f * band
    local high = x - low - damping * band
    band = band + f * high
    return low
  end
end

------------------------------------------------------------- instruments

local instruments = {}

function instruments.lead(note)
  local voice, octave, vibrato = saw(note.freq), sine(2 * note.freq), sine(5.5)
  local detuned = saw(note.freq * 1.006)
  local env, filter = adsr(0.02, 0.15, 0.6, 0.12, note.length * 0.9), lowpass(0.7)
  return function()
    local e = env()
    local x = 0.4 * voice() + 0.4 * detuned() + 0.2 * octave(1 + 0.004 * vibrato())
    return 0.5 * e * filter(x, 600 + 2600 * e)
  end, note.length + 0.12
end

function instruments.bass(note)
  local body, edge = sine(note.freq), saw(note.freq)
  local env, filter = adsr(0.005, 0.2, 0.5, 0.05, note.length * 0.8), lowpass(0.5)
  return function()
    local e = env()
    return e * (0.6 * body() + 0.4 * filter(edge(), 150 + 900 * e * e))
  end, note.length + 0.05
end

function instruments.drums(note)
  local hiss = noise(#note.what * 7919 + floor(note.start * 1000) + 1)
  if note.what == "k" then
    local t, tone = 0, sine(50)
    return function()
      t = t + 1 / RATE
      return 0.9 * math.exp(-9 * t) * tone(1 + 3 * math.exp(-40 * t))
    end, 0.4
  end
  local rate = note.what == "s" and 18 or 60
  local t, last = 0, 0
  return function()
    t = t + 1 / RATE
    local x = hiss()
    local y = x - last          -- a crude high-pass
    last = x
    return 0.25 * math.exp(-rate * t) * y
  end, note.what == "s" and 0.25 or 0.08
end

----------------------------------------------------------- mixing, effects

local function play(events, instrument, samples)
  local out = {}
  for i = 1, samples do out[i] = 0 end
  for _, note in ipairs(events) do
    local nextsample, seconds = instrument(note)
    local first = floor(note.start * RATE)
    for i = first + 1, math.min(samples, first + floor(seconds * RATE)) do
      out[i] = out[i] + nextsample()
    end
  end
  return out
end

local function echo(track, seconds, feedback)
  local d = floor(seconds * RATE)
  for i = d + 1, #track do track[i] = track[i] + feedback * track[i - d] end
end

-- Schroeder's reverb: parallel combs, then all-passes
local function reverb(input, delays, wet)
  local n, sum = #input, {}
  for i = 1, n do sum[i] = 0 end
  for _, d in ipairs(delays) do
    local ring, p = {}, 1
    for i = 1, d do ring[i] = 0 end
    for i = 1, n do
      local y = ring[p]
      ring[p] = input[i] + 0.77 * y
      sum[i] = sum[i] + y
      p = p == d and 1 or p + 1
    end
  end
  for _, d in ipairs { 225, 556 } do
    local ring, p = {}, 1
    for i = 1, d do ring[i] = 0 end
    for i = 1, n do
      local old, x = ring[p], sum[i]
      sum[i] = old - 0.5 * x
      ring[p] = x + 0.5 * sum[i]
      p = p % d + 1
    end
  end
  for i = 1, n do sum[i] = input[i] + wet * sum[i] end
  return sum
end

-- Strength of one frequency in a stretch of samples (Goertzel)
local function strength(track, from, count, freq)
  local c = 2 * math.cos(TWO_PI * freq / RATE)
  local s1, s2 = 0, 0
  for i = from, from + count - 1 do
    s1, s2 = track[i] + c * s1 - s2, s1
  end
  return math.sqrt(s1 * s1 + s2 * s2 - c * s1 * s2) * 2 / count
end

-------------------------------------------------------------------- wave

local function little(v, bytes)
  local t = {}
  for i = 1, bytes do
    t[i] = string.char(v % 256)
    v = floor(v / 256)
  end
  return table.concat(t)
end

local function wave(left, right)
  local peak = 0
  for i = 1, #left do peak = math.max(peak, math.abs(left[i]), math.abs(right[i])) end
  local gain, parts = 30000 / peak, {}
  for i = 1, #left do
    local l, r = floor(left[i] * gain + 0.5) % 65536, floor(right[i] * gain + 0.5) % 65536
    parts[i] = string.char(l % 256, floor(l / 256), r % 256, floor(r / 256))
  end
  local data = table.concat(parts)
  return "RIFF" .. little(36 + #data, 4) .. "WAVEfmt " .. little(16, 4) .. little(1, 2) ..
    little(2, 2) .. little(RATE, 4) .. little(RATE * 4, 4) .. little(4, 2) .. little(16, 2) ..
    "data" .. little(#data, 4) .. data, peak
end

local samples = floor((BEATS * BEAT + 0.15) * RATE)
local tracks, notes = {}, 0
for _, name in ipairs { "lead", "bass", "drums" } do
  local events = parse(arrange(verses[name], BARS))
  notes = notes + #events
  tracks[name] = play(events, instruments[name], samples)
end

-- the first bass note must sound at its pitch
local note = strength(tracks.bass, 1000, 4000, 110)
if note < 5 * strength(tracks.bass, 1000, 4000, 130) then error("the bass is out of tune") end

echo(tracks.lead, 1.5 * BEAT, 0.35)
local left, right = {}, {}
for i = 1, samples do
  local a, b, c = tracks.lead[i], tracks.bass[i], tracks.drums[i]
  left[i] = 0.6 * a + 0.5 * b + 0.35 * c
  right[i] = 0.4 * a + 0.5 * b + 0.55 * c
end
left = reverb(left, { 778, 808, 744, 711 }, 0.08)
right = reverb(right, { 801, 831, 767, 734 }, 0.08)

local file, peak = wave(left, right)
local a, b = 1, 0
for i = 1, #file do
  a = (a + file:byte(i)) % 65521
  b = (b + a) % 65521
end
local power = 0
for i = 1, samples do power = power + left[i] ^ 2 + right[i] ^ 2 end
print(string.format("%d beats, %d notes, %.3f s, a2 at %.6f", BEATS, notes, samples / RATE, note))
print(string.format("peak %.6f, rms %.6f", peak, math.sqrt(power / (2 * samples))))
print(string.format("wav: %d bytes, adler32 %04x%04x", #file, b, a))
