-- Forward-chaining rule engine for shop orders.  Rules are written as text,
-- compiled to closures, and fired by priority until nothing changes.

local RULES = [[
rule bulk        priority 50 when items >= 20 then discount + 5, tag bulk
rule big-order   priority 40 when subtotal > 500 and country == PT then discount + 4
rule loyal       priority 60 when years >= 3 then set level gold
rule very-loyal  priority 59 when years >= 8 and returns < 2 then set level platinum
rule gold        priority 30 when level == gold then discount + 3, set shipping 0
rule platinum    priority 30 when level == platinum then discount + 8, set shipping 0, tag vip
rule far         priority 20 when country in BR|US|JP and level != platinum then shipping + 15
rule heavy       priority 20 when weight > 30 then shipping + 9, tag heavy
rule heavy-far   priority 10 when tagged heavy and country in BR|JP then set review yes
rule risky       priority 15 when returns >= 5 then set review yes, set discount 0
rule capped      priority 5  when discount > 12 then set discount 12
rule free-gift   priority 4  when tagged vip and tagged bulk then tag gift
rule reviewed    priority 1  when review == yes then set status hold
rule accepted    priority 0  when review != yes then set status ok
]]

local function value(text) return tonumber(text) or text end

---------------------------------------------------------------- conditions
local comparisons = {
  ["=="] = function(a, b) return a == b end,
  ["!="] = function(a, b) return a ~= b end,
  [">"] = function(a, b) return a ~= nil and a > b end,
  ["<"] = function(a, b) return a ~= nil and a < b end,
  [">="] = function(a, b) return a ~= nil and a >= b end,
}

local function compileCondition(text)
  local tag = text:match("^tagged%s+(%S+)$")
  if tag then
    return function(facts) return facts.tags[tag] end
  end
  local field, op, operand = text:match("^(%S+)%s+(%S+)%s+(%S+)$")
  if op == "in" then
    local set = {}
    for item in operand:gmatch("[^|]+") do set[value(item)] = true end
    return function(facts) return set[facts[field]] end
  end
  local compare = assert(comparisons[op], "bad operator in: " .. text)
  operand = value(operand)
  return function(facts) return compare(facts[field], operand) end
end

local function all(conditions)
  if #conditions == 1 then return conditions[1] end
  return function(facts)
    for _, condition in ipairs(conditions) do
      if not condition(facts) then return false end
    end
    return true
  end
end

------------------------------------------------------------------ actions
-- An action returns whether it changed the facts.
local function compileAction(text)
  local tag = text:match("^tag%s+(%S+)$")
  if tag then
    return function(facts)
      if facts.tags[tag] then return false end
      facts.tags[tag] = true
      return true
    end
  end
  local field, new = text:match("^set%s+(%S+)%s+(%S+)$")
  if field then
    new = value(new)
    return function(facts)
      local changed = facts[field] ~= new
      facts[field] = new
      return changed
    end
  end
  local target, sign, amount = text:match("^(%S+)%s+([+-])%s+(%S+)$")
  assert(target, "bad action: " .. text)
  amount = tonumber(sign .. amount)
  return function(facts)
    facts[target] = (facts[target] or 0) + amount
    return true
  end
end

local function split(text, separator)
  local parts, start = {}, 1
  while true do
    local first, last = text:find(separator, start, true)
    parts[#parts + 1] = text:sub(start, (first or 0) - 1):match("^%s*(.-)%s*$")
    if not first then return parts end
    start = last + 1
  end
end

local function map(list, f)
  local out = {}
  for i, item in ipairs(list) do out[i] = f(item) end
  return out
end

local function compileRules(source)
  local rules = {}
  for line in source:gmatch("[^\n]+") do
    local name, priority, conditions, actions =
      line:match("^rule%s+(%S+)%s+priority%s+(%d+)%s+when%s+(.-)%s+then%s+(.+)$")
    assert(name, "bad rule: " .. line)
    rules[#rules + 1] = {
      name = name, priority = tonumber(priority), fired = 0,
      matches = all(map(split(conditions, " and "), compileCondition)),
      actions = map(split(actions, ","), compileAction),
    }
  end
  table.sort(rules, function(a, b)
    if a.priority ~= b.priority then return a.priority > b.priority end
    return a.name < b.name
  end)
  return rules
end

-- Each rule fires at most once per order; after a change the search restarts
local function run(rules, facts)
  local used, cycles = {}, 0
  local changed
  repeat
    changed = false
    cycles = cycles + 1
    for _, rule in ipairs(rules) do
      if not used[rule] and rule.matches(facts) then
        used[rule] = true
        rule.fired = rule.fired + 1
        for _, action in ipairs(rule.actions) do
          if action(facts) then changed = true end
        end
        if changed then break end
      end
    end
  until not changed
  return cycles
end

------------------------------------------------------------------ orders
local seed = 271828
local function random(n)
  seed = seed * 16807 % 2147483647
  return seed % n + 1
end

local COUNTRIES = { "PT", "BR", "US", "DE", "JP", "FR" }

local function makeOrder(id)
  local order = { id = id, country = COUNTRIES[random(#COUNTRIES)], years = random(12) - 1,
                  returns = random(7) - 1, items = 0, subtotal = 0, weight = 0,
                  discount = 0, shipping = 10, tags = {} }
  for _ = 1, random(6) do
    local quantity = random(8)
    order.items = order.items + quantity
    order.subtotal = order.subtotal + quantity * (random(4000) / 100)
    order.weight = order.weight + quantity * random(5) / 2
  end
  return order
end

local N = tonumber(arg and arg[1]) or 58000
local rules = compileRules(RULES)
local revenue, held, gifts, cycles = 0, 0, 0, 0
for id = 1, N do
  local order = makeOrder(id)
  cycles = cycles + run(rules, order)
  if order.status == "hold" then
    held = held + 1
  else
    revenue = revenue + order.subtotal * (1 - order.discount / 100) + order.shipping
  end
  if order.tags.gift then gifts = gifts + 1 end
end
local fired = {}
for i, rule in ipairs(rules) do fired[i] = string.format("%d", rule.fired) end
print(string.format("ruleengine revenue=%.2f held=%d gifts=%d cycles=%d fired=%s",
  revenue, held, gifts, cycles, table.concat(fired, ",")))
