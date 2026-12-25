--@ other small=2
-- Writes contact records as JSON, reads them back, changes a few fields and
-- compares the documents; also checks the messages for damaged input.

local ROUNDS = tonumber(arg and arg[1]) or 130

local json = {}

local escapes = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\t"] = "\\t", ["\r"] = "\\r" }
local unescapes = { n = "\n", t = "\t", r = "\r", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }

local function quote(s)
  return '"' .. s:gsub('[%c"\\]', function(c)
    return escapes[c] or string.format("\\u%04x", c:byte())
  end) .. '"'
end

local writers = {}
local function write(value, out, indent)
  local w = writers[type(value)]
  if not w then error("cannot encode a " .. type(value)) end
  w(value, out, indent)
end
function writers.string(v, out) out[#out + 1] = quote(v) end
function writers.boolean(v, out) out[#out + 1] = tostring(v) end
function writers.number(v, out)
  out[#out + 1] = v == math.floor(v) and string.format("%d", v) or string.format("%.4f", v)
end
function writers.table(v, out, indent)
  local inner = indent and indent .. "  "
  local newline = indent and "\n" .. inner or ""
  if #v > 0 or next(v) == nil then
    out[#out + 1] = "["
    for i, item in ipairs(v) do
      if i > 1 then out[#out + 1] = "," end
      out[#out + 1] = newline
      write(item, out, inner)
    end
    out[#out + 1] = (indent and #v > 0 and "\n" .. indent or "") .. "]"
    return
  end
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys)
  out[#out + 1] = "{"
  for i, k in ipairs(keys) do
    if i > 1 then out[#out + 1] = "," end
    out[#out + 1] = newline .. quote(k) .. (indent and ": " or ":")
    write(v[k], out, inner)
  end
  out[#out + 1] = (indent and "\n" .. indent or "") .. "}"
end

function json.encode(value, pretty)
  local out = {}
  write(value, out, pretty and "" or nil)
  return table.concat(out)
end

function json.decode(text)
  local pos = 1
  local function fail(message)
    local line = select(2, text:sub(1, pos):gsub("\n", "")) + 1
    error(string.format("line %d: %s", line, message), 0)
  end
  local function skip() pos = text:find("[^ \t\r\n]", pos) or #text + 1 end
  local value

  local function readString()
    local parts = {}
    pos = pos + 1
    while true do
      local stop = text:find('["\\]', pos)
      if not stop then fail("unfinished string") end
      parts[#parts + 1] = text:sub(pos, stop - 1)
      if text:sub(stop, stop) == '"' then
        pos = stop + 1
        return table.concat(parts)
      end
      local c = text:sub(stop + 1, stop + 1)
      if c == "u" then
        parts[#parts + 1] = string.char(tonumber(text:sub(stop + 2, stop + 5), 16) % 256)
        pos = stop + 6
      else
        parts[#parts + 1] = unescapes[c] or fail("bad escape \\" .. c)
        pos = stop + 2
      end
    end
  end
  local function readList(close, item)
    local result = {}
    pos = pos + 1
    skip()
    if text:sub(pos, pos) == close then pos = pos + 1; return result end
    while true do
      item(result)
      skip()
      local c = text:sub(pos, pos)
      pos = pos + 1
      if c == close then return result end
      if c ~= "," then fail("expected ',' or '" .. close .. "'") end
      skip()
    end
  end
  local function addItem(t) t[#t + 1] = value() end
  local function addPair(t)
    if text:sub(pos, pos) ~= '"' then fail("expected a key") end
    local k = readString()
    skip()
    if text:sub(pos, pos) ~= ":" then fail("expected ':'") end
    pos = pos + 1
    t[k] = value()
  end
  function value()
    skip()
    local c = text:sub(pos, pos)
    if c == '"' then return readString() end
    if c == "{" then return readList("}", addPair) end
    if c == "[" then return readList("]", addItem) end
    local num = text:match("^%-?%d+%.?%d*[eE]?[+-]?%d*", pos)
    if num then pos = pos + #num; return tonumber(num) end
    local word = text:match("^%a+", pos)
    if word == "true" or word == "false" then pos = pos + #word; return word == "true" end
    fail("unexpected " .. (c == "" and "end" or "'" .. c .. "'"))
  end
  local result = value()
  skip()
  if pos <= #text then fail("trailing characters") end
  return result
end

local function same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k, v in pairs(a) do if not same(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

local seed = 1009
local function rand(n)
  seed = (seed * 48271) % 2147483647
  return seed % n + 1
end
local first = { "Ana", "Bo", "Chen", "Dmitri", "Eve", "Farid" }
local tags = { "friend", "work", "gym \"team\"", "family", "tab\there", "back\\slash", "bell\7" }

local function contact(i)
  local c = { id = i, name = first[rand(#first)] .. " " .. string.char(64 + rand(26)) .. ".", active = rand(3) > 1, tags = {}, phones = {} }
  c.address = { street = rand(200) .. " Main St.\nFloor " .. rand(9), geo = { rand(18000) / 128 - 70, rand(9000) / 64 - 70 } }
  for k = 1, rand(4) - 1 do c.tags[k] = tags[rand(#tags)] end
  for k = 1, rand(3) do c.phones[k] = { kind = k == 1 and "home" or "mobile", number = string.format("%03d-%04d", rand(999), rand(9999)) } end
  return c
end

local book = { version = 3, contacts = {} }
for i = 1, 60 do book.contacts[i] = contact(i) end

local bytes, equal, changed, hash = 0, 0, 0, 0
for round = 1, ROUNDS do
  local text = json.encode(book, round % 2 == 0)
  local copy = json.decode(text)
  if json.encode(copy) == json.encode(book) then equal = equal + 1 end
  local victim = copy.contacts[rand(#copy.contacts)]
  victim.name = victim.name .. "!"
  table.insert(copy.contacts, contact(60 + round))
  table.remove(copy.contacts, rand(20))
  for i, c in ipairs(book.contacts) do
    if not same(c, copy.contacts[i]) then changed = changed + 1 end
  end
  book = copy
  bytes = bytes + #text
  hash = (hash * 31 + #text + text:byte(rand(#text))) % 1000000007
end

local problems = {}
for _, bad in ipairs({ '{"a":1,}', '[1 2]', '["open', '{"a":\n\n nope}', '[1] x', '"\\q"' }) do
  local _, err = pcall(json.decode, bad)
  problems[#problems + 1] = err
end
local _, err = pcall(json.encode, { print })
problems[#problems + 1] = err:match("cannot.*")
print(table.concat(problems, " | "))
print(string.format("rounds %d equal %d changed %d bytes %d hash %d", ROUNDS, equal, changed, bytes, hash))
