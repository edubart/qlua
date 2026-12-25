--@ numeric small=2
-- Finds the notes of a melody in a noisy signal: synthesis with harmonics,
-- a chain of biquad filters, then the YIN pitch estimator on every frame.
-- N is the number of notes; the tune starts again a semitone higher each time.

local total_notes = tonumber(arg and arg[1]) or 130

local RATE = 8000
local FRAME, HOP = 256, 1000
local MAX_LAG = 100
local TUNE = { 60, 62, 64, 65, 67, 67, 69, 69, 67, 65, 64, 62, 60 }   -- MIDI numbers
local NAMES = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" }

local function frequency(midi)
  return 440 * 2 ^ ((midi - 69) / 12)
end

local function note_of(freq)
  return math.floor(69 + 12 * math.log(freq / 440) / math.log(2) + 0.5)
end

local function note_name(midi)
  return NAMES[midi % 12 + 1] .. string.format("%d", math.floor(midi / 12) - 1)
end

local noise_state = 99
local function noise()
  noise_state = noise_state * 16807 % 2147483647
  return noise_state / 1073741823.5 - 1
end

local function synthesize(notes, samples_per_note)
  local signal = {}
  for _, midi in ipairs(notes) do
    local step = 2 * math.pi * frequency(midi) / RATE
    for i = 0, samples_per_note - 1 do
      local envelope = math.min(1, i / 200) * math.exp(-i / 4000)
      local phase = i * step
      local value = math.sin(phase) + 0.5 * math.sin(2 * phase) + 0.25 * math.sin(3 * phase)
      signal[#signal + 1] = envelope * value + 0.05 * noise()
    end
  end
  return signal
end

-- Returns a function that filters one sample; it keeps the last inputs and outputs.
local function biquad(kind, cutoff, q)
  local w = 2 * math.pi * cutoff / RATE
  local alpha, c = math.sin(w) / (2 * q), math.cos(w)
  local b0, b1
  if kind == "lowpass" then
    b0, b1 = (1 - c) / 2, 1 - c
  else
    b0, b1 = (1 + c) / 2, -(1 + c)
  end
  local a0, a1, a2 = 1 + alpha, -2 * c, 1 - alpha
  local x1, x2, y1, y2 = 0, 0, 0, 0
  return function(x)
    local y = (b0 * x + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2) / a0
    x2, x1 = x1, x
    y2, y1 = y1, y
    return y
  end
end

local function apply(filters, signal)
  local out = {}
  for i, x in ipairs(signal) do
    for _, filter in ipairs(filters) do x = filter(x) end
    out[i] = x
  end
  return out
end

-- YIN: first dip of the normalised difference function, refined by a parabola
local function yin(signal, start)
  local diff, sum = {}, 0
  for lag = 1, MAX_LAG do
    local d = 0
    for i = start, start + FRAME - 1 do
      local delta = signal[i] - signal[i + lag]
      d = d + delta * delta
    end
    sum = sum + d
    diff[lag] = sum > 0 and d * lag / sum or 1
  end
  local lag = 8
  while lag < MAX_LAG and diff[lag] > 0.15 do lag = lag + 1 end
  while lag < MAX_LAG and diff[lag + 1] < diff[lag] do lag = lag + 1 end
  if lag == MAX_LAG then return nil end
  local before, here, after = diff[lag - 1], diff[lag], diff[lag + 1]
  local shift = (before - after) / (2 * (before - 2 * here + after))
  return RATE / (lag + shift), 1 - here
end

local verses = math.ceil(total_notes / #TUNE)
local frames, voiced, clarity, cents = 0, 0, 0, 0
for verse = 1, verses do
  local notes = {}
  for i = 1, math.min(#TUNE, total_notes - (verse - 1) * #TUNE) do
    notes[i] = TUNE[i] + (verse - 1) % 12
  end
  local signal = apply({
    biquad("highpass", 80, 0.707),
    biquad("lowpass", 1500, 0.54),
    biquad("lowpass", 1500, 1.31),
  }, synthesize(notes, 4 * HOP))

  local heard = {}
  for i = 1, #notes do
    local votes, winner = {}, nil
    for frame = 0, 2 do
      local freq, sure = yin(signal, (i - 1) * 4 * HOP + frame * HOP + 501)
      frames = frames + 1
      if freq then
        local midi = note_of(freq)
        voiced = voiced + 1
        clarity = clarity + sure
        cents = cents + math.abs(1200 * math.log(freq / frequency(midi)) / math.log(2))
        votes[midi] = (votes[midi] or 0) + 1
        if not winner or votes[midi] > votes[winner] then winner = midi end
      end
    end
    if winner ~= notes[i] then error("misheard note " .. i .. " of verse " .. verse) end
    heard[i] = note_name(winner)
  end
  if verse == 1 or verse == verses then print(table.concat(heard, " ")) end
end
print(string.format("%d of %d frames voiced, clarity %.6f, off by %.4f cents",
  voiced, frames, clarity / voiced, cents / voiced))
