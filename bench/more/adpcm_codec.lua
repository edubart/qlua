--@ numeric small=9000
-- IMA ADPCM audio codec: synthesise a tune, pack it to 4 bits per sample in
-- blocks, decode it again and report the signal-to-noise ratio per block size.
local samples = tonumber(arg and arg[1]) or 400000

local floor = math.floor

local STEPS = {
  7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45,
  50, 55, 60, 66, 73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190, 209, 230,
  253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963,
  1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327,
  3660, 4026, 4428, 4871, 5358, 5894, 6484, 7132, 7845, 8630, 9493, 10442,
  11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794,
  32767,
}
local INDEX_SHIFT = { -1, -1, -1, -1, 2, 4, 6, 8 }

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function synthesise(n)
  local notes = { 220, 262, 330, 392, 440, 523, 392, 330 }
  local pcm, phase, noise = {}, 0.0, 12345
  for i = 1, n do
    local note = notes[floor((i - 1) / 4000) % #notes + 1]
    phase = phase + 2 * math.pi * note / 16000
    local env = 1 - ((i - 1) % 4000) / 5000
    noise = noise * 16807 % 2147483647
    local v = env * (9000 * math.sin(phase) + 3000 * math.sin(3 * phase))
      + (noise % 401 - 200)
    pcm[i] = clamp(floor(v + 0.5), -32768, 32767)
  end
  return pcm
end

-- the step both sides share: apply a 4-bit code to (predictor, index)
local function advance(predictor, index, nibble)
  local step = STEPS[index]
  local diff = floor(step / 8)
  local magnitude = nibble % 8
  if magnitude >= 4 then diff = diff + step end
  if magnitude % 4 >= 2 then diff = diff + floor(step / 2) end
  if magnitude % 2 >= 1 then diff = diff + floor(step / 4) end
  if nibble >= 8 then diff = -diff end
  predictor = clamp(predictor + diff, -32768, 32767)
  index = clamp(index + INDEX_SHIFT[magnitude + 1], 1, #STEPS)
  return predictor, index
end

local function encodeSample(sample, predictor, index)
  local step = STEPS[index]
  local delta = sample - predictor
  local nibble = 0
  if delta < 0 then nibble, delta = 8, -delta end
  if delta >= step then nibble, delta = nibble + 4, delta - step end
  step = floor(step / 2)
  if delta >= step then nibble, delta = nibble + 2, delta - step end
  step = floor(step / 2)
  if delta >= step then nibble = nibble + 1 end
  return nibble
end

local function encode(pcm, blockSize)
  local blocks = {}
  local index = 1
  for start = 1, #pcm, blockSize do
    local last = math.min(start + blockSize - 1, #pcm)
    local predictor = pcm[start]
    local block = { predictor = predictor, index = index, count = last - start }
    local bytes, pending = {}, nil
    for i = start + 1, last do
      local nibble = encodeSample(pcm[i], predictor, index)
      predictor, index = advance(predictor, index, nibble)
      if pending then
        bytes[#bytes + 1] = pending + nibble * 16
        pending = nil
      else
        pending = nibble
      end
    end
    if pending then bytes[#bytes + 1] = pending end
    block.bytes = bytes
    block.final = predictor
    blocks[#blocks + 1] = block
  end
  return blocks
end

local function decode(blocks)
  local out = {}
  for _, block in ipairs(blocks) do
    local predictor, index = block.predictor, block.index
    out[#out + 1] = predictor
    local bytes = block.bytes
    for k = 0, block.count - 1 do
      local byte = bytes[floor(k / 2) + 1]
      local nibble = k % 2 == 0 and byte % 16 or floor(byte / 16)
      predictor, index = advance(predictor, index, nibble)
      out[#out + 1] = predictor
    end
    if predictor ~= block.final then error("decoder drifted from encoder") end
  end
  return out
end

local pcm = synthesise(samples)
for _, blockSize in ipairs({ 256, 2041 }) do
  local blocks = encode(pcm, blockSize)
  local out = decode(blocks)
  if #out ~= #pcm then error("length mismatch") end
  local signal, noise, check, bytes = 0, 0, 0, 0
  for i = 1, #pcm do
    local e = pcm[i] - out[i]
    signal = signal + pcm[i] * pcm[i]
    noise = noise + e * e
    check = (check * 33 + out[i] + 32768) % 2147483647
  end
  for _, b in ipairs(blocks) do bytes = bytes + #b.bytes + 4 end
  print(string.format("block %d: %d blocks, %d bytes, snr %.4f dB, check %d",
    blockSize, #blocks, bytes, 10 * math.log(signal / noise) / math.log(10), check))
end
