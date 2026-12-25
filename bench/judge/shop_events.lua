--@ other small=2078
-- An event bus with priorities, wildcards and one-shot handlers drives an online
-- shop: order state machines, loyalty points, mail queue and an audit trail.

local CUSTOMERS = tonumber(arg and arg[1]) or 100000

local Bus = {}
Bus.__index = Bus

function Bus.new()
  return setmetatable({ handlers = {}, errors = {}, fired = 0, serial = 0 }, Bus)
end

function Bus:on(topic, handler, options)
  options = options or {}
  local list = self.handlers[topic] or {}
  self.handlers[topic] = list
  self.serial = self.serial + 1
  local entry = { fn = handler, priority = options.priority or 0, once = options.once, serial = self.serial }
  list[#list + 1] = entry
  table.sort(list, function(a, b)
    if a.priority ~= b.priority then return a.priority > b.priority end
    return a.serial < b.serial
  end)
  return function()
    for i, e in ipairs(list) do
      if e == entry then table.remove(list, i); return true end
    end
    return false
  end
end

function Bus:dispatch(list, topic, ...)
  if not list then return true end
  local i = 1
  while i <= #list do
    local entry = list[i]
    if entry.once then table.remove(list, i) else i = i + 1 end
    local ok, result = pcall(entry.fn, topic, ...)
    if not ok then
      local text = type(result) == "table" and result.reason or "crash"
      self.errors[text] = (self.errors[text] or 0) + 1
    elseif result == "stop" then
      return false
    end
  end
  return true
end

function Bus:emit(topic, ...)
  self.fired = self.fired + 1
  if not self:dispatch(self.handlers[topic], topic, ...) then return false end
  local family = topic:match("^(%a+)%.")
  if family then self:dispatch(self.handlers[family .. ".*"], topic, ...) end
  return true
end

local transitions = {
  created = { pay = "paid", cancel = "cancelled" },
  paid = { pack = "packed", refund = "refunded" },
  packed = { ship = "shipped", refund = "refunded" },
  shipped = { deliver = "delivered", lose = "refunded" },
  delivered = { returned = "refunded" },
}

local Order = {}
Order.__index = Order
function Order.new(bus, id, customer, cents)
  local o = setmetatable({ bus = bus, id = id, customer = customer, cents = cents, state = "created", log = {} }, Order)
  bus:emit("order.created", o)
  return o
end
function Order:apply(action)
  local target = transitions[self.state] and transitions[self.state][action]
  if not target then
    error({ reason = "cannot " .. action .. " when " .. self.state }, 0)
  end
  self.log[#self.log + 1] = self.state .. ">" .. target
  self.state = target
  self.bus:emit("order." .. target, self, action)
  return self
end

local bus = Bus.new()
local points, mails, audit, revenue = {}, {}, { count = 0, digest = 0 }, 0

bus:on("order.*", function(topic, order, ...)
  audit.count = audit.count + 1
  audit.digest = (audit.digest * 17 + #topic + order.id + select("#", ...)) % 1000003
end)
bus:on("order.paid", function(_, order)
  revenue = revenue + order.cents
  points[order.customer] = (points[order.customer] or 0) + math.floor(order.cents / 100)
end, { priority = 5 })
bus:on("order.refunded", function(_, order)
  revenue = revenue - order.cents
  points[order.customer] = points[order.customer] - math.floor(order.cents / 100)
end, { priority = 5 })
bus:on("order.paid", function(_, order)
  if order.cents % 97 == 0 then error({ reason = "fraud check offline" }) end
end)
bus:on("order.cancelled", function(_, order)
  if order.cents < 1000 then return "stop" end
end, { priority = 10 })

local function mailer(template)
  return function(_, order)
    mails[#mails + 1] = template:gsub("%$(%w+)", function(k) return tostring(order[k]) end)
  end
end
bus:on("order.shipped", mailer("Order $id is on its way, $customer!"))
bus:on("order.refunded", mailer("Refund for order $id: $cents cents"))
bus:on("order.paid", mailer("First sale ever: $id"), { once = true })
bus:on("mail.flush", function()
  local bytes = #table.concat(mails, "\n")
  mails = {}
  audit.digest = (audit.digest + bytes) % 1000003
end)

local seed = 271828
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n + 1
end

local scripts = {
  { "pay", "pack", "ship", "deliver" },
  { "pay", "pack", "ship", "deliver", "returned" },
  { "pay", "pack", "ship", "lose" },
  { "pay", "refund", "ship" },
  { "cancel" },
  { "cancel", "pay" },
  { "pay", "pay" },
}
local tally, refused = {}, {}
for i = 1, CUSTOMERS do
  local mute
  if i % 500 == 0 then mute = bus:on("order.created", function() return "stop" end, { priority = 99 }) end
  local order = Order.new(bus, i, "customer" .. rand(400), 100 + rand(20000))
  for _, action in ipairs(scripts[rand(#scripts)]) do
    local ok, err = pcall(order.apply, order, action)
    if not ok then refused[err.reason] = (refused[err.reason] or 0) + 1 end
  end
  tally[order.state] = (tally[order.state] or 0) + 1
  if mute then mute() end
  if i % 100 == 0 then bus:emit("mail.flush") end
end

local function sorted(t)
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys)
  for i, k in ipairs(keys) do keys[i] = string.format("%s: %d", k, t[k]) end
  return table.concat(keys, ", ")
end
local allPoints = 0
for _, p in pairs(points) do allPoints = allPoints + p end
print(sorted(tally))
print(sorted(refused) .. " / " .. sorted(bus.errors))
print(string.format("events %d audit %d digest %d revenue %.2f points %d", bus.fired, audit.count, audit.digest, revenue / 100, allPoints))
