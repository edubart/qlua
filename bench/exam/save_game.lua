--@ other small=3
-- Saving and loading game worlds as text: writer with sorted keys and shared
-- references, a hand written reader, migrations of old versions, and a diff.

local WORLDS = tonumber(arg and arg[1]) or 170

local rng = 90210
local function roll(n)
  rng = (rng * 16807) % 2147483647
  return rng % n + 1
end

-- writer ----------------------------------------------------------

local escapes = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\t"] = "\\t" }

local function sortedKeys(t)
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b)
    if type(a) ~= type(b) then return type(a) < type(b) end
    return a < b
  end)
  return keys
end

local function countReferences(t, seen)
  seen[t] = (seen[t] or 0) + 1
  if seen[t] > 1 then return end
  for _, v in pairs(t) do
    if type(v) == "table" then countReferences(v, seen) end
  end
end

local function serialize(root)
  local seen, names, count, out = {}, {}, 0, {}
  countReferences(root, seen)
  local function write(v)
    local kind = type(v)
    if kind == "string" then
      out[#out + 1] = '"' .. v:gsub('["\\\n\t]', escapes) .. '"'
    elseif kind == "number" then
      out[#out + 1] = string.format(v == math.floor(v) and "%d" or "%.6f", v)
    elseif kind == "boolean" then
      out[#out + 1] = v and "yes" or "no"
    elseif kind == "table" then
      if names[v] then
        out[#out + 1] = "@" .. names[v]
        return
      end
      if seen[v] > 1 then
        count = count + 1
        names[v] = count
        out[#out + 1] = "&" .. count .. " "
      end
      out[#out + 1] = "{"
      for i, k in ipairs(sortedKeys(v)) do
        if i > 1 then out[#out + 1] = "," end
        if type(k) == "number" then out[#out + 1] = string.format("[%d]=", k) else out[#out + 1] = k .. "=" end
        write(v[k])
      end
      out[#out + 1] = "}"
    else
      error("cannot save a " .. kind, 0)
    end
  end
  write(root)
  return table.concat(out)
end

-- reader ----------------------------------------------------------

local unescapes = { n = "\n", t = "\t" }

local function deserialize(text)
  local pos, shared = 1, {}
  local value

  local function fail(what) error(string.format("%s at %d", what, pos), 0) end
  local function accept(pattern)
    local s, e, capture = text:find("^%s*" .. pattern, pos)
    if not s then return nil end
    pos = e + 1
    return capture or true
  end

  local function readTable(id)
    local t = {}
    if id then shared[id] = t end
    if accept("}") then return t end
    repeat
      local key = accept("([%a_][%w_]*)%s*=") or tonumber(accept("%[(%d+)%]%s*=") or fail("key expected"))
      t[key] = value()
    until not accept(",")
    return accept("}") and t or fail("'}' expected")
  end

  local function readString()
    local from = pos
    while true do
      local at = text:find('["\\]', pos)
      if not at then fail("open string") end
      if text:sub(at, at) == '"' then
        pos = at + 1
        return (text:sub(from, at - 1):gsub("\\(.)", function(c) return unescapes[c] or c end))
      end
      pos = at + 2
    end
  end

  function value()
    if accept('"') then return readString() end
    if accept("{") then return readTable() end
    local number = accept("(%-?%d+%.?%d*)")
    if number then return tonumber(number) end
    local id = accept("&(%d+)%s*{")
    if id then return readTable(id) end
    id = accept("@(%d+)")
    if id then return shared[id] or fail("unknown reference") end
    if accept("yes") then return true end
    if accept("no") then return false end
    fail("value expected")
  end

  local v = value()
  if text:find("%S", pos) then fail("text after the end") end
  return v
end

-- the world -------------------------------------------------------

local kinds = { "sword", "rope", "lamp", "apple", "key" }
local function newWorld(size, version)
  local world = { version = version, title = 'The "' .. kinds[roll(5)] .. '" of\tKings\n', rooms = {}, actors = {} }
  for i = 1, size do
    world.rooms[i] = { name = "room_" .. i, lit = roll(2) == 1, exits = {}, items = {} }
  end
  for _, room in ipairs(world.rooms) do
    for _, dir in ipairs { "north", "east", "down" } do
      if roll(3) > 1 then room.exits[dir] = world.rooms[roll(size)] end
    end
    for k = 1, roll(4) - 1 do room.items[k] = { kind = kinds[roll(#kinds)], weight = roll(4000) / 64 } end
  end
  for i = 1, math.floor(size / 2) do
    world.actors[i] = { name = "actor_" .. i, at = world.rooms[roll(size)], hp = roll(20) - 3, gold = roll(900) }
  end
  return world
end

local migrations = {
  [1] = function(w)
    for _, a in ipairs(w.actors) do a.purse, a.gold = { copper = a.gold * 10 }, nil end
  end,
  [2] = function(w)
    for _, r in ipairs(w.rooms) do
      r.load = 0
      for _, item in ipairs(r.items) do r.load = r.load + item.weight end
    end
  end,
}

local function load(text)
  local world = deserialize(text)
  while migrations[world.version] do
    migrations[world.version](world)
    world.version = world.version + 1
  end
  return world
end

local function differences(a, b, path, found, seen)
  if seen[a] then return found end
  seen[a] = true
  for _, k in ipairs(sortedKeys(a)) do
    local x, y = a[k], b[k]
    if type(x) == "table" and type(y) == "table" then
      differences(x, y, path .. "." .. k, found, seen)
    elseif x ~= y then
      found[#found + 1] = path .. "." .. k
    end
  end
  return found
end

local bytes, changes, failures, sum = 0, 0, 0, 0
for i = 1, WORLDS do
  local world = newWorld(20 + i % 30, 1 + i % 3)
  local text = serialize(world)
  local loaded = load(text)
  local again = serialize(loaded)
  if serialize(deserialize(again)) ~= again then error("round trip failed") end
  changes = changes + #differences(world, loaded, "world", {}, {})
  local ok, err = pcall(load, text:sub(1, #text - roll(200)))
  if not ok then failures = failures + 1 end
  if i == 1 then print("damaged file: " .. err) end
  bytes = bytes + #text + #again
  for c = 1, #again, 11 do sum = (sum * 31 + again:byte(c)) % 1000000007 end
end
print(string.format("%d worlds, %d bytes, %d changed fields, %d damaged files refused", WORLDS, bytes, changes, failures))
print(string.format("checksum %d", sum))
