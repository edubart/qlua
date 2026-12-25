--@ other small=300
-- A telemetry link: messages are serialised to a binary format (varints, strings, lists), cut into
-- checksummed frames, sent over a lossy, reordering, corrupting channel with retransmission, rebuilt.
-- N is the number of messages.
local N = tonumber(arg and arg[1]) or 16000

local floor, char, byte = math.floor, string.char, string.byte

local noise = 1234567
local function chance(k)
  noise = (noise * 48271) % 2147483647
  return noise % k
end

-- unsigned varint, seven bits per byte; signed values are zigzag coded
local function putUint(out, v)
  while v >= 128 do
    out[#out + 1] = char(128 + v % 128)
    v = floor(v / 128)
  end
  out[#out + 1] = char(v)
end

local function getUint(s, pos)
  local v, scale = 0, 1
  while true do
    local b = byte(s, pos)
    pos = pos + 1
    if b < 128 then return v + b * scale, pos end
    v = v + (b - 128) * scale
    scale = scale * 128
  end
end

-- a schema is a list of fields; each type has a writer and a reader
local codec = {}
codec.uint = { put = putUint, get = getUint }
codec.int = {
  put = function(out, v) putUint(out, v >= 0 and v * 2 or -v * 2 - 1) end,
  get = function(s, pos)
    local v, p = getUint(s, pos)
    if v % 2 == 0 then return v / 2, p end
    return -(v + 1) / 2, p
  end,
}
codec.text = {
  put = function(out, v)
    putUint(out, #v)
    out[#out + 1] = v
  end,
  get = function(s, pos)
    local len, p = getUint(s, pos)
    return s:sub(p, p + len - 1), p + len
  end,
}
codec.samples = {
  put = function(out, list)
    putUint(out, #list)
    local last = 0
    for i = 1, #list do
      codec.int.put(out, list[i] - last)
      last = list[i]
    end
  end,
  get = function(s, pos)
    local count, p = getUint(s, pos)
    local list, last = {}, 0
    for i = 1, count do
      local delta
      delta, p = codec.int.get(s, p)
      last = last + delta
      list[i] = last
    end
    return list, p
  end,
}

local schemas = {
  { name = "position", { "vehicle", "uint" }, { "lat", "int" }, { "lon", "int" }, { "speed", "uint" } },
  { name = "sensor", { "vehicle", "uint" }, { "label", "text" }, { "values", "samples" } },
  { name = "alarm", { "vehicle", "uint" }, { "code", "uint" }, { "note", "text" } },
}

local function serialise(msg)
  local out = { char(msg.type) }
  for _, field in ipairs(schemas[msg.type]) do
    codec[field[2]].put(out, msg[field[1]])
  end
  return table.concat(out)
end

local function deserialise(data)
  local msg = { type = byte(data, 1) }
  local pos = 2
  for _, field in ipairs(schemas[msg.type]) do
    msg[field[1]], pos = codec[field[2]].get(data, pos)
  end
  assert(pos == #data + 1, "trailing bytes")
  return msg
end

local function checksum(s)
  local a, b = 1, 0
  for i = 1, #s do
    a = (a + byte(s, i)) % 65521
    b = (b + a) % 65521
  end
  return b * 65536 + a
end

local function u32(v)
  return char(floor(v / 16777216) % 256, floor(v / 65536) % 256, floor(v / 256) % 256, v % 256)
end

local function readU32(s, pos)
  local a, b, c, d = byte(s, pos, pos + 3)
  return ((a * 256 + b) * 256 + c) * 256 + d
end

local MTU = 24

local function frames(seq, data)
  local list = {}
  local total = math.ceil(#data / MTU)
  for part = 1, total do
    local head = { char(0x7E) }
    putUint(head, seq)
    putUint(head, part)
    putUint(head, total)
    local chunk = data:sub((part - 1) * MTU + 1, part * MTU)
    local body = table.concat(head) .. char(#chunk) .. chunk
    list[part] = body .. u32(checksum(body))
  end
  return list
end

local function parseFrame(f)
  local body = f:sub(1, -5)
  if byte(body, 1) ~= 0x7E or checksum(body) ~= readU32(f, #f - 3) then return nil end
  local seq, part, total, pos
  seq, pos = getUint(body, 2)
  part, pos = getUint(body, pos)
  total, pos = getUint(body, pos)
  local len = byte(body, pos)
  return seq, part, total, body:sub(pos + 1, pos + len)
end

local stats = { sent = 0, lost = 0, damaged = 0, duplicate = 0, rounds = 0, bytes = 0 }

local function channel(queue)
  local arrived = {}
  for _, f in ipairs(queue) do
    stats.sent = stats.sent + 1
    stats.bytes = stats.bytes + #f
    local fate = chance(100)
    if fate < 8 then
      stats.lost = stats.lost + 1
    else
      if fate < 13 then
        local at = 1 + chance(#f)
        f = f:sub(1, at - 1) .. char((byte(f, at) + 1 + chance(255)) % 256) .. f:sub(at + 1)
      end
      local slot = math.max(1, #arrived + 1 - chance(4))
      table.insert(arrived, slot, f)
      if fate >= 97 then arrived[#arrived + 1] = f end
    end
  end
  return arrived
end

local words = { "engine", "brake", "door", "fuel", "tyre", "battery", "coolant", "cabin" }

local function randomMessage(i)
  local kind = 1 + chance(3)
  local msg = { type = kind, vehicle = 1 + chance(5000) }
  if kind == 1 then
    msg.lat = chance(180000000) - 90000000
    msg.lon = chance(360000000) - 180000000
    msg.speed = chance(200)
  elseif kind == 2 then
    msg.label = words[1 + chance(#words)] .. "-" .. chance(10)
    msg.values = {}
    local v = chance(2000) - 1000
    for k = 1, 8 + chance(60) do
      v = v + chance(41) - 20
      msg.values[k] = v
    end
  else
    msg.code = chance(100000)
    local note = {}
    for k = 1, 1 + chance(12) do note[k] = words[1 + chance(#words)] end
    msg.note = table.concat(note, " ")
  end
  return msg
end

-- sender and receiver, a window of messages at a time
local digest, delivered, kinds = 0, 0, { 0, 0, 0 }
local WINDOW = 16

for base = 1, N, WINDOW do
  local pending, inbox = {}, {}
  for seq = base, math.min(N, base + WINDOW - 1) do
    local data = serialise(randomMessage(seq))
    pending[seq] = { data = data, frames = frames(seq, data), have = {}, count = 0 }
    inbox[#inbox + 1] = seq
  end
  local open = #inbox
  while open > 0 do
    stats.rounds = stats.rounds + 1
    assert(stats.rounds < N * 10, "link never finished")
    local queue = {}
    for _, seq in ipairs(inbox) do
      local p = pending[seq]
      if not p.done then
        for part, f in ipairs(p.frames) do
          if not p.have[part] then queue[#queue + 1] = f end
        end
      end
    end
    for _, f in ipairs(channel(queue)) do
      local seq, part, total, chunk = parseFrame(f)
      if not seq then
        stats.damaged = stats.damaged + 1
      else
        local p = pending[seq]
        if p.have[part] then
          stats.duplicate = stats.duplicate + 1
        else
          p.have[part] = chunk
          p.count = p.count + 1
          if p.count == total then
            local data = table.concat(p.have)
            assert(data == p.data, "reassembly differs")
            local msg = deserialise(data)
            assert(serialise(msg) == data, "round trip differs")
            kinds[msg.type] = kinds[msg.type] + 1
            digest = (digest * 1000003 + checksum(data) + msg.vehicle) % 2147483647
            p.done = true
            delivered = delivered + 1
            open = open - 1
          end
        end
      end
    end
  end
end

assert(delivered == N)
print(string.format("delivered %d (position %d, sensor %d, alarm %d)", delivered, kinds[1], kinds[2], kinds[3]))
print(string.format("frames %d bytes %d lost %d damaged %d duplicate %d rounds %d",
  stats.sent, stats.bytes, stats.lost, stats.damaged, stats.duplicate, stats.rounds))
print(string.format("digest %d", digest))
