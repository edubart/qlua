--@ other small=2949
-- Shop checkout with a rule engine. Discount rules are written as text, compiled into
-- closures, and applied to customers' baskets by priority until nothing more fires.

local ORDERS = tonumber(arg and arg[1]) or 170000

local ruleText = [[
rule "loyal customer" priority 50
  when customer.years >= 5 and basket.total > 3000
  then percent 5
rule "tea month" priority 80
  when basket.tea >= 3 and not basket.voucher
  then percent_on tea 20
rule "bulk cups" priority 70
  when basket.cups >= 12 or (basket.cups >= 6 and customer.group == "trade")
  then amount 450
rule "free delivery" priority 10
  when basket.total >= 5000 or customer.country == "NL" and basket.total >= 2500
  then no_shipping
rule "trade" priority 90 exclusive
  when customer.group == "trade" and basket.total > 20000
  then percent 12
rule "first order" priority 40
  when customer.orders == 0
  then gift "sample box"
rule "sweet tooth" priority 30
  when basket.biscuits * 2 >= basket.items and basket.biscuits > 1
  then percent_on biscuits 15
rule "blocked" priority 100 exclusive
  when customer.debt - customer.credit > 10000
  then refuse "open invoices"
]]
-- expression parser, precedence climbing; every node becomes a function of the facts
local operators = {
  ["or"]  = { 1, function(a, b) return function(f) return a(f) or b(f) end end },
  ["and"] = { 2, function(a, b) return function(f) return a(f) and b(f) end end },
  ["=="] = { 3, function(a, b) return function(f) return a(f) == b(f) end end },
  [">="] = { 3, function(a, b) return function(f) return a(f) >= b(f) end end },
  ["<="] = { 3, function(a, b) return function(f) return a(f) <= b(f) end end },
  [">"]  = { 3, function(a, b) return function(f) return a(f) > b(f) end end },
  ["<"]  = { 3, function(a, b) return function(f) return a(f) < b(f) end end },
  ["+"]  = { 4, function(a, b) return function(f) return a(f) + b(f) end end },
  ["-"]  = { 4, function(a, b) return function(f) return a(f) - b(f) end end },
  ["*"]  = { 5, function(a, b) return function(f) return a(f) * b(f) end end },
}

local function lex(text)
  local out, i = {}, 1
  while i <= #text do
    local s, e = text:find("^%s+", i)
    if not s then
      s, e = text:find('^"[^"]*"', i)
      if not s then s, e = text:find("^[%a_][%w_%.]*", i) end
      if not s then s, e = text:find("^%d+", i) end
      if not s then s, e = text:find("^[=<>]=", i) end
      if not s then s, e = i, i end
      out[#out + 1] = text:sub(s, e)
    end
    i = e + 1
  end
  return out
end

local function compile(tokens, names)
  local i = 1
  local expression
  local function primary()
    local t = tokens[i]
    i = i + 1
    if t == "(" then
      local e = expression(1)
      if tokens[i] ~= ")" then error("missing )") end
      i = i + 1
      return e
    elseif t == "not" then
      local e = expression(3)
      return function(f) return not e(f) end
    elseif t:match("^%d") then
      local n = tonumber(t)
      return function() return n end
    elseif t:match('^"') then
      local s = t:sub(2, -2)
      return function() return s end
    end
    local object, field = t:match("^(%a+)%.([%w_]+)$")
    if not object then error("bad word " .. t) end
    names[object .. "." .. field] = true
    return function(f) return f[object][field] end
  end
  function expression(min)
    local left = primary()
    while true do
      local op = operators[tokens[i]]
      if not op or op[1] < min then return left end
      i = i + 1
      left = op[2](left, expression(op[1] + 1))
    end
  end
  local e = expression(1)
  if tokens[i] then error("unexpected " .. tokens[i]) end
  return e
end

local actions = {
  percent = function(p) return function(b) b.discount = b.discount + math.floor(b.total * p / 100) end end,
  percent_on = function(kind, p)
    return function(b) b.discount = b.discount + math.floor((b.value[kind] or 0) * p / 100) end
  end,
  amount = function(a) return function(b) b.discount = b.discount + math.min(a, b.total) end end,
  no_shipping = function() return function(b) b.shipping = 0 end end,
  gift = function(name) return function(b) b.gifts[#b.gifts + 1] = name end end,
  refuse = function(why) return function(b) b.refused = why end end,
}

local function loadRules(text)
  local rules = {}
  for head, cond, act in text:gmatch('rule ([^\n]+)\n%s*when ([^\n]+)\n%s*then ([^\n]+)') do
    local name, priority, flags = head:match('^"([^"]+)" priority (%d+)%s*(.*)$')
    local words = {}
    for _, w in ipairs(lex(act)) do words[#words + 1] = tonumber(w) or (w:gsub('"', "")) end
    local make = actions[table.remove(words, 1)] or error("unknown action in " .. name)
    local uses = {}
    rules[#rules + 1] = { name = name, priority = tonumber(priority), exclusive = flags == "exclusive",
      test = compile(lex(cond), uses), action = make((table.unpack or unpack)(words)), fired = 0, uses = uses }
  end
  table.sort(rules, function(a, b) return a.priority > b.priority end)
  return rules
end

local catalogue = {
  { sku = "T1", kind = "tea", price = 749 }, { sku = "T2", kind = "tea", price = 1295 },
  { sku = "C1", kind = "cups", price = 390 }, { sku = "C2", kind = "cups", price = 820 },
  { sku = "B1", kind = "biscuits", price = 310 }, { sku = "K1", kind = "kettles", price = 5900 },
}

local seed = 8191
local function random(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

local customers = {}
for i = 1, 200 do
  customers[i] = { id = i, years = random(9), orders = 0, group = random(5) == 0 and "trade" or "home",
    country = ({ "NL", "DE", "FR" })[random(3) + 1], debt = 0, credit = random(3) * 1000 }
end

local function basketFor(customer)
  local b = { total = 0, items = 0, discount = 0, shipping = 595, gifts = {}, value = {}, voucher = random(6) == 0,
    tea = 0, cups = 0, biscuits = 0, kettles = 0, lines = {} }
  for _ = 1, 1 + random(5) do
    local p = catalogue[random(#catalogue) + 1]
    local n = 1 + random(customer.group == "trade" and 14 or 4)
    b.lines[#b.lines + 1] = { product = p, count = n }
    b.total = b.total + n * p.price
    b.items = b.items + n
    b[p.kind] = b[p.kind] + n
    b.value[p.kind] = (b.value[p.kind] or 0) + n * p.price
  end
  return b
end

local function apply(rules, facts)
  local fired = {}
  for _, rule in ipairs(rules) do
    if rule.test(facts) then
      rule.action(facts.basket)
      rule.fired = rule.fired + 1
      fired[#fired + 1] = rule.name
      if rule.exclusive then break end
    end
  end
  return fired
end

local rules = loadRules(ruleText)
local revenue, discounts, refused, sum = 0, 0, 0, 0
for _ = 1, ORDERS do
  local customer = customers[random(#customers) + 1]
  local basket = basketFor(customer)
  local fired = apply(rules, { customer = customer, basket = basket })
  if basket.refused then
    refused = refused + 1
    customer.debt = 0
  else
    local due = basket.total - basket.discount + basket.shipping
    revenue = revenue + due
    discounts = discounts + basket.discount
    customer.orders = customer.orders + 1
    if random(4) == 0 then customer.debt = customer.debt + due end
  end
  local receipt = table.concat(fired, ",") .. "|" .. table.concat(basket.gifts, ",")
  sum = (sum * 31 + #receipt * 7 + basket.discount) % 1000000007
end
for _, r in ipairs(rules) do
  local n = 0
  for _ in pairs(r.uses) do n = n + 1 end
  print(string.format("%-15s fired %6d  (%d facts)", r.name, r.fired, n))
end
print(string.format("revenue %d, discounts %d, refused %d, checksum %d", revenue, discounts, refused, sum))
