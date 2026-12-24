--@ other small=1
-- A small self-contained JSON encoder/decoder in pure Lua. Repeatedly encodes
-- a generated nested document, decodes it back, re-encodes and checksums.

local N = tonumber(arg and arg[1]) or 72

local byte, sub, find, format, char =
  string.byte, string.sub, string.find, string.format, string.char
local concat = table.concat

---------------------------------------------------------------- encoder

local escapes = {
  ['"'] = '\\"', ['\\'] = '\\\\', ['\b'] = '\\b', ['\f'] = '\\f',
  ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t',
}

local function escape_char(c)
  return escapes[c] or format("\\u%04x", byte(c))
end

local function encode_string(s, out)
  out[#out + 1] = '"'
  out[#out + 1] = (string.gsub(s, '[%c"\\]', escape_char))
  out[#out + 1] = '"'
end

local encode_value

local function encode_number(v, out)
  if v == math.floor(v) and v > -1e15 and v < 1e15 then
    out[#out + 1] = format("%d", v)
  else
    out[#out + 1] = format("%.14g", v)
  end
end

-- Objects are tables that carry an ordered key list in field '__keys'
-- (a common trick to keep a stable key order); every other table is
-- encoded as an array.
local function encode_table(t, out)
  local keys = t.__keys
  if keys then
    out[#out + 1] = "{"
    for i = 1, #keys do
      if i > 1 then out[#out + 1] = "," end
      local k = keys[i]
      encode_string(k, out)
      out[#out + 1] = ":"
      encode_value(t[k], out)
    end
    out[#out + 1] = "}"
  else
    out[#out + 1] = "["
    for i = 1, #t do
      if i > 1 then out[#out + 1] = "," end
      encode_value(t[i], out)
    end
    out[#out + 1] = "]"
  end
end

function encode_value(v, out)
  local tv = type(v)
  if tv == "string" then
    encode_string(v, out)
  elseif tv == "number" then
    encode_number(v, out)
  elseif tv == "boolean" then
    out[#out + 1] = v and "true" or "false"
  elseif tv == "table" then
    encode_table(v, out)
  elseif v == nil then
    out[#out + 1] = "null"
  else
    error("cannot encode " .. tv)
  end
end

local function encode(v)
  local out = {}
  encode_value(v, out)
  return concat(out)
end

---------------------------------------------------------------- decoder

local decode_value

local function skip_ws(s, i)
  local _, e = find(s, "^[ \t\r\n]*", i)
  return e + 1
end

local unescape = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }

local function decode_string(s, i)
  -- s[i] is the opening quote
  local parts = {}
  local j = i + 1
  while true do
    local c = byte(s, j)
    if c == 34 then -- "
      parts[#parts + 1] = sub(s, i + 1, j - 1)
      return concat(parts), j + 1
    elseif c == 92 then -- backslash
      parts[#parts + 1] = sub(s, i + 1, j - 1)
      local e = sub(s, j + 1, j + 1)
      if e == "u" then
        parts[#parts + 1] = char(tonumber(sub(s, j + 2, j + 5), 16))
        j = j + 6
      else
        parts[#parts + 1] = unescape[e] or e
        j = j + 2
      end
      i = j - 1
    elseif c == nil then
      error("unterminated string")
    else
      j = j + 1
    end
  end
end

local function decode_number(s, i)
  local _, e = find(s, "^-?%d+%.?%d*[eE]?[-+]?%d*", i)
  return tonumber(sub(s, i, e)), e + 1
end

local function decode_array(s, i)
  local arr = {}
  i = skip_ws(s, i + 1)
  if byte(s, i) == 93 then return arr, i + 1 end -- ]
  while true do
    local v
    v, i = decode_value(s, i)
    arr[#arr + 1] = v
    i = skip_ws(s, i)
    local c = byte(s, i)
    if c == 93 then return arr, i + 1 end
    if c ~= 44 then error("expected ',' in array") end
    i = skip_ws(s, i + 1)
  end
end

local function decode_object(s, i)
  local obj, keys = {}, {}
  obj.__keys = keys
  i = skip_ws(s, i + 1)
  if byte(s, i) == 125 then return obj, i + 1 end -- }
  while true do
    if byte(s, i) ~= 34 then error("expected key") end
    local k
    k, i = decode_string(s, i)
    i = skip_ws(s, i)
    if byte(s, i) ~= 58 then error("expected ':'") end
    i = skip_ws(s, i + 1)
    local v
    v, i = decode_value(s, i)
    keys[#keys + 1] = k
    obj[k] = v
    i = skip_ws(s, i)
    local c = byte(s, i)
    if c == 125 then return obj, i + 1 end
    if c ~= 44 then error("expected ',' in object") end
    i = skip_ws(s, i + 1)
  end
end

function decode_value(s, i)
  local c = byte(s, i)
  if c == 123 then return decode_object(s, i)
  elseif c == 91 then return decode_array(s, i)
  elseif c == 34 then return decode_string(s, i)
  elseif c == 116 then return true, i + 4
  elseif c == 102 then return false, i + 5
  elseif c == 110 then return nil, i + 4
  else return decode_number(s, i)
  end
end

local function decode(s)
  return (decode_value(s, skip_ws(s, 1)))
end

---------------------------------------------------------------- document

local seed = 7
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

local function object(...)
  local o = { __keys = {} }
  local n = select("#", ...)
  for i = 1, n, 2 do
    local k, v = select(i, ...)
    o.__keys[#o.__keys + 1] = k
    o[k] = v
  end
  return o
end

local NAMES = { "alpha", "beta", "gamma", "delta", "epsilon", "zeta", "eta", "theta" }

local function make_doc(nitems)
  local items = {}
  for i = 1, nitems do
    local tags = {}
    for t = 1, rand(5) + 1 do tags[t] = NAMES[rand(#NAMES) + 1] end
    items[i] = object(
      "id", i,
      "name", NAMES[rand(#NAMES) + 1] .. "-" .. format("%d", rand(10000)),
      "price", rand(100000) / 100,
      "active", rand(2) == 1,
      "tags", tags,
      "dims", object("w", rand(500), "h", rand(500), "d", rand(500)),
      "note", 'line "quoted"\n\ttabbed \\ slash'
    )
  end
  return object("version", 3, "title", "inventory", "items", items)
end

---------------------------------------------------------------- driver

local function checksum_value(v)
  local tv = type(v)
  if tv == "number" then return math.floor(v * 100) % 1000003
  elseif tv == "string" then return #v + (byte(v, 1) or 0)
  elseif tv == "boolean" then return v and 1 or 2
  elseif tv == "table" then
    local sum = 0
    if v.__keys then
      for i, k in ipairs(v.__keys) do sum = sum + i * #k + checksum_value(v[k]) end
    else
      for i = 1, #v do sum = sum + checksum_value(v[i]) end
    end
    return sum % 1000003
  end
  return 0
end

local doc = make_doc(400)
local check = 0
for iter = 1, N do
  doc.version = iter
  local text = encode(doc)
  local back = decode(text)
  local again = encode(back)
  if again ~= text then error("round trip mismatch") end
  check = (check + #text + checksum_value(back)) % 1000000007
end

print(string.format("json %d", check))
