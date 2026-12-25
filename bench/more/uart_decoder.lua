--@ numeric small=120
-- A software serial receiver: a noisy, drifting line signal is oversampled and
-- decoded by a state machine (start bit, 8 data bits, even parity, stop bit).
local messageBytes = tonumber(arg and arg[1]) or 12000

local floor = math.floor
local OVERSAMPLE = 16
local IDLE, START, DATA, PARITY, STOP, RECOVER = 1, 2, 3, 4, 5, 6

local function lcg(seed)
  return function(m)
    seed = seed * 48271 % 2147483647
    return seed % m
  end
end

local function transmit(data, noise, rand)
  local line, t = {}, 0
  local bitTime = 0.0
  local function hold(level, bits)
    bitTime = bitTime + bits * OVERSAMPLE * 1.004  -- sender clock is slightly slow
    while t < bitTime do
      t = t + 1
      local v = level
      if rand(1000) < noise then v = 1 - v end
      line[t] = v
    end
  end
  hold(1, 3)
  for _, value in ipairs(data) do
    hold(0, 1)
    local v, ones = value, 0
    for _ = 1, 8 do
      local b = v % 2
      hold(b, 1)
      ones = ones + b
      v = floor(v / 2)
    end
    hold(ones % 2, 1)
    hold(1, 1 + (rand(8) == 0 and rand(3) or 0))
  end
  hold(1, 3)
  return line
end

local function receive(line)
  local out = {}
  local errors = { glitch = 0, parity = 0, framing = 0 }
  local state, clock, votes, value, weight, bits, ones = IDLE, 0, 0, 0, 1, 0, 0

  for t = 1, #line do
    local level = line[t]
    if state == IDLE then
      if level == 0 then state, clock, votes = START, 0, 0 end
    elseif state == RECOVER then
      if level == 1 then
        clock = clock + 1
        if clock >= OVERSAMPLE then state = IDLE end
      else
        clock = 0
      end
    else
      clock = clock + 1
      if clock >= 7 and clock <= 9 then votes = votes + level end
      local bit = votes >= 2 and 1 or 0
      if state == START then
        if clock == 9 and bit == 1 then
          state = IDLE
          errors.glitch = errors.glitch + 1
        elseif clock == OVERSAMPLE - 1 then
          state, clock, votes, value, weight, bits, ones = DATA, 0, 0, 0, 1, 0, 0
        end
      elseif state == DATA then
        if clock == OVERSAMPLE then
          value = value + bit * weight
          weight, bits, ones = weight * 2, bits + 1, ones + bit
          clock, votes = 0, 0
          if bits == 8 then state = PARITY end
        end
      elseif state == PARITY then
        if clock == OVERSAMPLE then
          if bit ~= ones % 2 then
            errors.parity = errors.parity + 1
            value = -1
          end
          state, clock, votes = STOP, 0, 0
        end
      elseif state == STOP then
        if clock == 10 then  -- leave early so the next start edge is not missed
          if bit == 1 then
            out[#out + 1] = value
            state = IDLE
          else
            errors.framing = errors.framing + 1
            state, clock = RECOVER, 0
          end
        end
      end
    end
  end
  return out, errors
end

local rand = lcg(77)
local message = {}
for i = 1, messageBytes do message[i] = rand(256) end

for _, noise in ipairs({ 0, 5, 30 }) do
  local line = transmit(message, noise, rand)
  local got, errors = receive(line)
  local good, sum = 0, 0
  for i, v in ipairs(got) do
    if v >= 0 then
      good = good + 1
      sum = (sum * 257 + v) % 1000000007
    end
  end
  if noise == 0 then
    if #got ~= #message then error("clean line lost bytes") end
    for i = 1, #message do
      if got[i] ~= message[i] then error("clean line corrupted byte " .. i) end
    end
  end
  print(string.format("noise %d: samples %d frames %d good %d glitch %d parity %d framing %d sum %d",
    noise, #line, #got, good, errors.glitch, errors.parity, errors.framing, sum))
end
