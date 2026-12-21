-- Saves plain data as readable Lua source ("return { ... }") with sorted keys
-- and shared subtables, and loads it back.

local loadstring = loadstring or load
local format, concat, sort = string.format, table.concat, table.sort

local reserved = {}
for word in ([[and break do else elseif end false for function global goto if in
  local nil not or repeat return then true until while]]):gmatch("%a+") do
  reserved[word] = true
end

local function isName(s)
  return type(s) == "string" and s:find("^[%a_][%w_]*$") and not reserved[s]
end

local function scalar(value)
  local kind = type(value)
  if kind == "string" then return format("%q", value) end
  if kind == "number" then
    if value == math.floor(value) and math.abs(value) < 2 ^ 53 then return format("%d", value) end
    return format("%.17g", value)
  end
  if kind == "boolean" then return value and "true" or "false" end
  error("cannot save a " .. kind)
end

-- Numbers first, then strings, both in order
local function byKey(a, b)
  local ta, tb = type(a), type(b)
  if ta ~= tb then return ta == "number" end
  return a < b
end

local function findShared(value, counts)
  if type(value) ~= "table" then return end
  counts[value] = (counts[value] or 0) + 1
  if counts[value] == 1 then
    for _, item in pairs(value) do findShared(item, counts) end
  end
end

local function serialize(root)
  local out, counts, names, shared = {}, {}, {}, 0
  local function put(s) out[#out + 1] = s end
  local write

  local function writeFields(t, indent)
    local inner = indent .. "  "
    local length = #t
    local flat = length > 0 and length <= 8
    for i = 1, length do flat = flat and type(t[i]) ~= "table" end
    local keys = {}
    for key in pairs(t) do
      if not (type(key) == "number" and key >= 1 and key <= length and key % 1 == 0) then
        keys[#keys + 1] = key
      end
    end
    if #keys == 0 and length == 0 then return put("{}") end
    if #keys == 0 and flat then
      local items = {}
      for i = 1, length do items[i] = scalar(t[i]) end
      return put("{ " .. concat(items, ", ") .. " }")
    end
    put("{\n")
    for i = 1, length do
      put(inner)
      write(t[i], inner)
      put(",\n")
    end
    sort(keys, byKey)
    for _, key in ipairs(keys) do
      put(inner)
      put(isName(key) and key or "[" .. scalar(key) .. "]")
      put(" = ")
      write(t[key], inner)
      put(",\n")
    end
    put(indent)
    put("}")
  end

  function write(value, indent)
    if type(value) ~= "table" then return put(scalar(value)) end
    if names[value] then return put(names[value]) end
    writeFields(value, indent)
  end

  -- Tables used more than once become entries of a local 'shared', innermost first
  local function hoist(value, seen)
    if type(value) ~= "table" or seen[value] then return end
    seen[value] = true
    local keys = {}
    for key in pairs(value) do keys[#keys + 1] = key end
    sort(keys, byKey)
    for _, key in ipairs(keys) do hoist(value[key], seen) end
    if counts[value] > 1 then
      shared = shared + 1
      put(format("shared[%d] = ", shared))
      writeFields(value, "")
      put("\n")
      names[value] = format("shared[%d]", shared)
    end
  end

  findShared(root, counts)
  put("local shared = {}\n")
  hoist(root, {})
  put("return ")
  write(root, "")
  put("\n")
  return concat(out), shared
end

local function equal(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for key, value in pairs(a) do
    if not equal(value, b[key]) then return false end
  end
  for key in pairs(b) do
    if a[key] == nil then return false end
  end
  return true
end

---------------------------------------------------------------- a saved game
local seed = 5150
local function random(n)
  seed = seed * 16807 % 2147483647
  return seed % n + 1
end

local kinds = { "sword", "potion", "map", "lantern", "rope" }

local function makeSave(level)
  local guild = { name = 'The "Quiet" Ones', motto = "first line\nsecond line", ranks = { 1, 5, 20 } }
  local save = { version = 3, level = level, seed = random(100000), paused = level % 2 == 0,
                 players = {}, world = { ["end"] = "north gate", ["time of day"] = random(24) / 7, tiles = {} } }
  for i = 1, 6 do
    local bag = {}
    for slot = 1, random(8) do
      bag[slot] = { kind = kinds[random(#kinds)], weight = random(100) / 8, magic = random(4) == 1 or nil }
    end
    save.players[i] = { name = "player_" .. i, guild = i % 2 == 0 and guild or nil, bag = bag,
                        position = { random(500) / 4, random(500) / 4 }, stats = { hp = random(99), mp = random(50) } }
  end
  for y = 1, 12 do
    local row = {}
    for x = 1, 16 do row[x] = random(9) end
    save.world.tiles[y] = row
  end
  for _ = 1, 10 do save.world[random(1000) + 100] = "marker " .. random(50) end
  return save
end

local N = tonumber(arg and arg[1]) or 600
local bytes, tables, check = 0, 0, 0
for level = 1, N do
  local save = makeSave(level)
  local text, shared = serialize(save)
  local loaded = assert(loadstring(text))()
  assert(equal(save, loaded) and loaded.players[2].guild == loaded.players[4].guild)
  bytes, tables = bytes + #text, tables + shared
  for i = 1, #text, 61 do check = (check * 31 + text:byte(i)) % 1000003 end
end
print(string.format("luaserial saves=%d bytes=%d shared=%d check=%d", N, bytes, tables, check))
