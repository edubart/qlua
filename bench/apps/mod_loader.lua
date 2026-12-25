--@ other small=4000
-- A game scripting host: mods declare dependencies, register and patch item definitions, hook
-- game events with priorities and start quest scripts as coroutines; then a village is simulated.
-- N is the number of game ticks.
local n = tonumber(arg and arg[1]) or 300000

local floor = math.floor

local seed = 977
local function roll(k)
  seed = (seed * 48271) % 2147483647
  return seed % k
end

local function copy(t)
  local out = {}
  for k, v in pairs(t) do
    out[k] = type(v) == "table" and copy(v) or v
  end
  return out
end

local function sortedKeys(t)
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys)
  return keys
end

---------------------------------------------------------------- events
local function newBus()
  local handlers, serial = {}, 0
  local bus = {}
  function bus.on(event, priority, fn)
    local list = handlers[event]
    if not list then list = {}; handlers[event] = list end
    serial = serial + 1
    list[#list + 1] = { priority = priority, serial = serial, fn = fn }
    table.sort(list, function(a, b)
      if a.priority ~= b.priority then return a.priority > b.priority end
      return a.serial < b.serial
    end)
  end
  function bus.emit(event, data)
    for _, h in ipairs(handlers[event] or {}) do
      if h.fn(data) == false then
        data.cancelled = true
        break
      end
    end
    return data
  end
  return bus
end

---------------------------------------------------------------- mods
local mods = {}
local function mod(name, requires, setup)
  mods[name] = { name = name, requires = requires, setup = setup }
end

mod("economy", { "core" }, function(api)
  api.patch("bread", function(item) item.price = item.price + 1 end)
  api.on("sell", 10, function(e)
    local stock = api.village.stock[e.item] or 0
    if stock > 40 then e.price = floor(e.price * 0.5)
    elseif stock < 5 then e.price = e.price * 2 end
  end)
  api.on("day", 0, function(e)
    local v = api.village
    local tax = floor(v.gold / 20)
    v.gold = v.gold - tax
    v.taxes = v.taxes + tax
  end)
end)

mod("core", {}, function(api)
  api.define("wheat", { price = 2, tags = { "crop" } })
  api.define("flour", { price = 5, needs = { wheat = 2 }, tags = { "good" } })
  api.define("bread", { price = 11, needs = { flour = 1, wood = 1 }, tags = { "good", "food" } })
  api.define("wood", { price = 3, tags = { "raw" } })
  api.define("plank", { price = 8, needs = { wood = 2 }, tags = { "good" } })
  api.on("harvest", 0, function(e) api.give(e.item, e.amount) end)
  api.on("craft", 0, function(e)
    local item = api.item(e.item)
    for _, need in ipairs(sortedKeys(item.needs)) do
      api.take(need, item.needs[need])
    end
    api.give(e.item, 1)
  end)
end)

mod("furniture", { "core", "economy" }, function(api)
  api.define("chair", { price = 30, needs = { plank = 3 }, tags = { "good", "luxury" } })
  api.define("table", { price = 55, needs = { plank = 5, wood = 1 }, tags = { "good", "luxury" } })
  api.on("sell", 5, function(e)
    for _, tag in ipairs(api.item(e.item).tags) do
      if tag == "luxury" and api.village.gold > 5000 then e.price = e.price + 7 end
    end
  end)
end)

mod("weather", { "core" }, function(api)
  local rain = 0
  api.on("day", 5, function(e)
    rain = (rain * 3 + roll(10)) % 17
    api.village.weather = rain > 11 and "storm" or (rain > 5 and "rain" or "sun")
  end)
  api.on("harvest", 20, function(e)
    local w = api.village.weather
    if w == "storm" and e.item == "wheat" then return false end
    if w == "rain" then e.amount = e.amount + 1 end
  end)
end)

mod("quests", { "furniture" }, function(api)
  local function deliver(item, amount, reward)
    local have = 0
    while have < amount do
      local ev, data = coroutine.yield()
      if ev == "craft" and data.item == item then have = have + 1 end
    end
    api.village.gold = api.village.gold + reward
    return reward
  end
  api.quest("baker", function()
    while true do
      deliver("bread", 10, 25)
      deliver("flour", 5, 10)
    end
  end)
  api.quest("carpenter", function()
    local reward = 20
    while true do
      deliver("chair", 3, reward)
      deliver("table", 1, reward * 2)
      reward = reward + 5
    end
  end)
  api.quest("lumberjack", function()
    while true do
      local ev, data = coroutine.yield()
      if ev == "harvest" and data.item == "wood" and data.amount >= 3 then
        api.village.gold = api.village.gold + 1
      end
    end
  end)
end)

---------------------------------------------------------------- host
local function loadOrder()
  local order, state = {}, {}
  local function visit(name)
    if state[name] == "done" then return end
    assert(state[name] ~= "busy", "dependency cycle")
    state[name] = "busy"
    for _, r in ipairs(assert(mods[name], "missing mod").requires) do visit(r) end
    state[name] = "done"
    order[#order + 1] = name
  end
  for _, name in ipairs(sortedKeys(mods)) do visit(name) end
  return order
end

local village = { gold = 100, taxes = 0, stock = {}, made = 0, used = 0, weather = "sun", cancelled = 0 }
local items, quests, bus = {}, {}, newBus()

local api = {
  village = village,
  on = bus.on,
  define = function(name, def) def.needs = def.needs or {}; items[name] = def end,
  patch = function(name, fn)
    local item = copy(items[name])
    fn(item)
    items[name] = item
  end,
  item = function(name) return items[name] end,
  give = function(name, amount)
    village.stock[name] = (village.stock[name] or 0) + amount
    village.made = village.made + amount
  end,
  take = function(name, amount)
    local have = village.stock[name] or 0
    assert(have >= amount, "negative stock of " .. name)
    village.stock[name] = have - amount
    village.used = village.used + amount
  end,
  quest = function(name, body)
    local co = coroutine.create(body)
    assert(coroutine.resume(co))
    quests[#quests + 1] = { name = name, co = co, steps = 0 }
  end,
}

local order = loadOrder()
for _, name in ipairs(order) do mods[name].setup(api) end

local function fire(event, data)
  bus.emit(event, data)
  if data.cancelled then
    village.cancelled = village.cancelled + 1
    return data
  end
  for _, q in ipairs(quests) do
    local ok, err = coroutine.resume(q.co, event, data)
    if not ok then error(err) end
    q.steps = q.steps + 1
  end
  return data
end

local names = sortedKeys(items)

local function canCraft(name)
  local needs, any = items[name].needs, false
  for need, amount in pairs(needs) do
    any = true
    if (village.stock[need] or 0) < amount then return false end
  end
  return any
end

local jobs = {
  farmer = function() fire("harvest", { item = "wheat", amount = 1 + roll(3) }) end,
  woodsman = function() fire("harvest", { item = "wood", amount = 1 + roll(3) }) end,
  artisan = function()
    local options = {}
    for i = 1, #names do
      if canCraft(names[i]) then options[#options + 1] = names[i] end
    end
    if #options > 0 then fire("craft", { item = options[roll(#options) + 1] }) end
  end,
  trader = function()
    local best, value = nil, 0
    for _, name in ipairs(names) do
      local v = (village.stock[name] or 0) * items[name].price
      if v > value then best, value = name, v end
    end
    if best then
      local sale = fire("sell", { item = best, price = items[best].price })
      api.take(best, 1)
      village.gold = village.gold + sale.price
    end
  end,
}

local roster = { "farmer", "woodsman", "artisan", "farmer", "artisan", "trader", "woodsman", "artisan" }
for tick = 1, n do
  if tick % 24 == 1 then fire("day", { number = floor(tick / 24) }) end
  local who = roster[roll(#roster) + 1]
  jobs[who]()
end

local left, stock = 0, {}
for _, name in ipairs(names) do
  local have = village.stock[name] or 0
  left = left + have
  stock[#stock + 1] = string.format("%s:%d", name, have)
end
assert(village.made - village.used == left, "stock does not add up")

print("loaded " .. table.concat(order, " > "))
print(string.format("gold %d taxes %d made %d used %d cancelled %d", village.gold, village.taxes, village.made, village.used, village.cancelled))
print("stock " .. table.concat(stock, " "))
local steps = {}
for _, q in ipairs(quests) do steps[#steps + 1] = string.format("%s:%d:%s", q.name, q.steps, coroutine.status(q.co)) end
print("quests " .. table.concat(steps, " "))
