-- LZW compression and decompression of generated text. The compressor's
-- dictionary maps strings to codes; the decompressor's maps codes back to
-- strings. The dictionary is reset when it reaches 4096 entries (12-bit
-- codes), as classic implementations do.

local N = tonumber(arg and arg[1]) or 100

local MAX_CODES = 4096

local seed = 2024
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

local words = { "the", "quick", "brown", "fox", "jumps", "over", "lazy", "dog",
                "and", "then", "runs", "away", "from", "a", "big", "red",
                "barn", "while", "farmer", "sleeps", "under", "old", "tree" }

local function make_text(nwords)
  local buf = {}
  for i = 1, nwords do
    buf[#buf + 1] = words[1 + rand(#words)]
    if rand(12) == 0 then
      buf[#buf + 1] = ".\n"
    else
      buf[#buf + 1] = " "
    end
  end
  return table.concat(buf)
end

local function initial_dict()
  local dict = {}
  for i = 0, 255 do
    dict[string.char(i)] = i
  end
  return dict, 256
end

local function compress(input)
  local dict, next_code = initial_dict()
  local out = {}
  local w = ""
  for i = 1, #input do
    local c = input:sub(i, i)
    local wc = w .. c
    if dict[wc] then
      w = wc
    else
      out[#out + 1] = dict[w]
      if next_code < MAX_CODES then
        dict[wc] = next_code
        next_code = next_code + 1
      else
        dict, next_code = initial_dict()
      end
      w = c
    end
  end
  if w ~= "" then
    out[#out + 1] = dict[w]
  end
  return out
end

local function decompress(codes)
  local function reset()
    local dict = {}
    for i = 0, 255 do
      dict[i] = string.char(i)
    end
    return dict, 256
  end
  local dict, next_code = reset()
  local out = {}
  local w = nil  -- previous phrase; nil right after a (re)start
  for i = 1, #codes do
    local k = codes[i]
    local entry = dict[k]
    if w == nil then
      if not entry then error("bad first code " .. k) end
    else
      if not entry then
        if k ~= next_code then error("bad code " .. k) end
        entry = w .. w:sub(1, 1)  -- the cScSc case
      end
      dict[next_code] = w .. entry:sub(1, 1)
      next_code = next_code + 1
    end
    out[#out + 1] = entry
    w = entry
    -- The compressor resets its dictionary when it fills up; the code
    -- after that is decoded with a fresh dictionary and adds nothing.
    if next_code == MAX_CODES then
      dict, next_code = reset()
      w = nil
    end
  end
  return table.concat(out)
end

-- Known answer: the classic example.
do
  local codes = compress("TOBEORNOTTOBEORTOBEORNOT")
  local expect = { 84, 79, 66, 69, 79, 82, 78, 79, 84, 256, 258, 260, 265,
                   259, 261, 263 }
  if #codes ~= #expect then error("known-answer length") end
  for i = 1, #expect do
    if codes[i] ~= expect[i] then error("known-answer code " .. i) end
  end
  if decompress(codes) ~= "TOBEORNOTTOBEORTOBEORNOT" then
    error("known-answer decompress")
  end
end

local total_in, total_codes, checksum = 0, 0, 0
for round = 1, N do
  local text = make_text(6000)
  local codes = compress(text)
  local back = decompress(codes)
  if back ~= text then
    error("round trip mismatch in round " .. round)
  end
  total_in = total_in + #text
  total_codes = total_codes + #codes
  for i = 1, #codes, 13 do
    checksum = (checksum * 31 + codes[i]) % 1000000007
  end
end

print(string.format("lzw in=%d codes=%d checksum=%d", total_in, total_codes, checksum))
