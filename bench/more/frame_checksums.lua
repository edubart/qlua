--@ numeric small=60
-- Checksums in plain arithmetic: CRC-32 (with a nibble table for xor), Adler-32
-- and Fletcher-32 over many packets, then detection of single corrupted bytes.
local packets = tonumber(arg and arg[1]) or 7500

local floor, byte, char = math.floor, string.byte, string.char

local nibbleXor = {}
for a = 0, 15 do
  for b = 0, 15 do
    local r, p, x, y = 0, 1, a, b
    for _ = 1, 4 do
      if x % 2 ~= y % 2 then r = r + p end
      x, y, p = floor(x / 2), floor(y / 2), p * 2
    end
    nibbleXor[a * 16 + b] = r
  end
end

local function xor8(a, b)
  return nibbleXor[floor(a / 16) * 16 + floor(b / 16)] * 16 + nibbleXor[(a % 16) * 16 + b % 16]
end

local function xor32(a, b)
  local result, place = 0, 1
  for _ = 1, 4 do
    result = result + xor8(a % 256, b % 256) * place
    a, b, place = floor(a / 256), floor(b / 256), place * 256
  end
  return result
end

local crcTable = {}
for n = 0, 255 do
  local c = n
  for _ = 1, 8 do
    if c % 2 == 1 then
      c = xor32(3988292384, floor(c / 2))  -- 0xEDB88320
    else
      c = floor(c / 2)
    end
  end
  crcTable[n] = c
end

local function crc32(s)
  local c = 4294967295
  for i = 1, #s do
    local index = xor8(c % 256, byte(s, i))
    c = xor32(crcTable[index], floor(c / 256))
  end
  return 4294967295 - c
end

local function adler32(s)
  local a, b = 1, 0
  for i = 1, #s do
    a = (a + byte(s, i)) % 65521
    b = (b + a) % 65521
  end
  return b * 65536 + a
end

local function fletcher32(s)
  local a, b = 0, 0
  for i = 1, #s, 2 do
    local lo, hi = byte(s, i, i + 1)
    a = (a + lo + (hi or 0) * 256) % 65535
    b = (b + a) % 65535
  end
  return b * 65536 + a
end

if crc32("123456789") ~= 3421780262 then error("crc32 wrong") end
if adler32("Wikipedia") ~= 300286872 then error("adler32 wrong") end
if fletcher32("abcde") ~= 4031760169 then error("fletcher32 wrong") end

local seed = 5
local function nextByte()
  seed = seed * 16807 % 2147483647
  return floor(seed / 256) % 256
end

local function makePacket(id)
  local parts = { char(floor(id / 256) % 256, id % 256) }
  local length = 16 + nextByte() % 96
  for i = 1, length do parts[#parts + 1] = char(nextByte()) end
  return table.concat(parts)
end

local sumCrc, sumAdler, sumFletcher, bytes, caught = 0, 0, 0, 0, 0
for id = 1, packets do
  local p = makePacket(id)
  local c, a, f = crc32(p), adler32(p), fletcher32(p)
  sumCrc = (sumCrc + c) % 4294967296
  sumAdler = (sumAdler + a) % 4294967296
  sumFletcher = (sumFletcher + f) % 4294967296
  bytes = bytes + #p

  local at = nextByte() % #p + 1
  local bad = p:sub(1, at - 1) .. char((p:byte(at) + 1 + nextByte() % 255) % 256) .. p:sub(at + 1)
  if crc32(bad) == c then error("crc32 missed a corrupted byte") end
  if adler32(bad) ~= a then caught = caught + 1 end
end

print(string.format("packets %d bytes %d", packets, bytes))
print(string.format("crc %.0f adler %.0f fletcher %.0f", sumCrc, sumAdler, sumFletcher))
print(string.format("adler caught %d of %d", caught, packets))
