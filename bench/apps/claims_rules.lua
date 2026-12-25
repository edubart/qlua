--@ other small=1000
-- An insurance claims workflow: a forward-chaining rule engine derives facts about each claim,
-- and a state machine moves claims through review, approval and payment. N is the number of claims.
local n = tonumber(arg and arg[1]) or 52000

local state = 2718281
local function random(a, b)
  state = state * 16807 % 2147483647
  return a + state % (b - a + 1)
end

----------------------------------------------------------------- rule engine

local operators = {
  [">"] = function(a, b) return a > b end,
  ["<"] = function(a, b) return a < b end,
  [">="] = function(a, b) return a >= b end,
  ["=="] = function(a, b) return a == b end,
  ["~="] = function(a, b) return a ~= b end,
  ["in"] = function(a, b) return b[a] == true end,
}

-- turns { "amount", ">", 100 } and { any = {...} } trees into predicates
local function compile(cond)
  if cond.any or cond.all then
    local parts = {}
    for i, c in ipairs(cond.any or cond.all) do parts[i] = compile(c) end
    local wanted = cond.any ~= nil
    return function(facts)
      for i = 1, #parts do
        if parts[i](facts) == wanted then return wanted end
      end
      return not wanted
    end
  end
  local field, op, value = cond[1], operators[cond[2]], cond[3]
  return function(facts)
    local actual = facts[field]
    if actual == nil then return false end
    return op(actual, value)
  end
end

local Engine = {}
Engine.__index = Engine

function Engine.new(definitions)
  local rules = {}
  for i, d in ipairs(definitions) do
    rules[i] = { name = d.name, salience = d.salience or 0, order = i, test = compile(d.when), action = d.action, fired = 0 }
  end
  table.sort(rules, function(a, b)
    if a.salience ~= b.salience then return a.salience > b.salience end
    return a.order < b.order
  end)
  return setmetatable({ rules = rules }, Engine)
end

function Engine:run(facts)
  local done, trace = {}, {}
  local again = true
  while again do
    again = false
    for _, rule in ipairs(self.rules) do
      if not done[rule] and rule.test(facts) then
        done[rule] = true
        rule.fired = rule.fired + 1
        trace[#trace + 1] = rule.name
        rule.action(facts)
        again = true
        break
      end
    end
  end
  return trace
end

local function set(field, value)
  return function(f) f[field] = value end
end
local function score(points)
  return function(f) f.risk = f.risk + points end
end

local engine = Engine.new {
  { name = "young-policy", when = { "policyAge", "<", 3 }, action = score(30) },
  { name = "loyal", when = { "policyAge", ">", 60 }, action = score(-15) },
  { name = "frequent", when = { "previous", ">=", 3 }, action = score(25) },
  { name = "late-report", when = { "delay", ">", 30 }, action = score(20) },
  { name = "round-sum", when = { all = { { "amount", ">", 1000 }, { "roundSum", "==", true } } }, action = score(10) },
  { name = "big", salience = 5, when = { "amount", ">", 20000 }, action = set("size", "large") },
  { name = "small", salience = 5, when = { "amount", "<", 800 }, action = set("size", "small") },
  { name = "weekend-theft", when = { all = { { "kind", "==", "theft" }, { "weekday", ">", 5 } } }, action = score(15) },
  { name = "no-police", when = { all = { { "kind", "in", { theft = true, vandalism = true } }, { "police", "==", false } } }, action = score(35) },
  { name = "suspicious", salience = -5, when = { "risk", ">=", 60 }, action = set("flag", "investigate") },
  { name = "watch", salience = -6, when = { all = { { "risk", ">=", 35 }, { "risk", "<", 60 } } }, action = set("flag", "manual") },
  { name = "fast-track", salience = -10, when = { all = { { "size", "==", "small" }, { "risk", "<", 35 } } }, action = set("route", "auto") },
  { name = "senior", salience = -10, when = { any = { { "size", "==", "large" }, { "flag", "==", "investigate" } } }, action = set("route", "senior") },
  { name = "standard", salience = -20, when = { "risk", ">", -1000 }, action = function(f) f.route = f.route or "adjuster" end },
}

----------------------------------------------------------------- workflow

local transitions = {
  new       = { assess = "assessed" },
  assessed  = { approve = "approved", ask = "waiting", refer = "inquiry", reject = "rejected" },
  waiting   = { receive = "assessed", expire = "closed" },
  inquiry   = { clear = "assessed", reject = "rejected" },
  approved  = { pay = "paid" },
  rejected  = { appeal = "assessed", close = "closed" },
  paid      = { close = "closed" },
}

local function fire(claim, event)
  local nextState = transitions[claim.state] and transitions[claim.state][event]
  if not nextState then
    error(string.format("claim %d: cannot %s when %s", claim.id, event, claim.state))
  end
  claim.history[#claim.history + 1] = event
  claim.state = nextState
end

local kinds = { "collision", "theft", "glass", "water", "vandalism" }
local deductible = { collision = 500, theft = 250, glass = 100, water = 300, vandalism = 200 }

local function newClaim(id)
  local amount = random(1, 10) == 1 and random(15000, 60000) or random(80, 9000)
  if random(1, 8) == 1 then amount = amount - amount % 500 + 500 end
  local facts = {
    kind = kinds[random(1, #kinds)],
    amount = amount,
    roundSum = amount % 500 == 0,
    policyAge = random(0, 120),
    previous = random(0, 4),
    delay = random(0, 45),
    weekday = random(1, 7),
    police = random(1, 3) > 1,
    risk = 0,
  }
  return { id = id, facts = facts, state = "new", history = {}, asked = 0 }
end

local reserve, paid = 0, 0
local actions = {}

function actions.new(claim)
  claim.trace = engine:run(claim.facts)
  fire(claim, "assess")
end

function actions.assessed(claim)
  local f = claim.facts
  if f.flag == "investigate" and not claim.investigated then
    fire(claim, "refer")
  elseif f.flag == "manual" and claim.asked < 2 then
    claim.asked = claim.asked + 1
    fire(claim, "ask")
  elseif f.amount <= deductible[f.kind] or (claim.investigated and f.risk >= 80) then
    fire(claim, "reject")
  else
    claim.payout = f.amount - deductible[f.kind]
    if f.route == "adjuster" then claim.payout = claim.payout - math.floor(claim.payout * random(0, 15) / 100) end
    reserve = reserve + claim.payout
    fire(claim, "approve")
  end
end

function actions.waiting(claim)
  if random(1, 6) == 1 then
    fire(claim, "expire")
  else
    claim.facts.risk = claim.facts.risk - random(0, 10)
    fire(claim, "receive")
  end
end

function actions.inquiry(claim)
  claim.investigated = true
  if random(1, 4) == 1 then fire(claim, "reject") else fire(claim, "clear") end
end

function actions.approved(claim)
  reserve = reserve - claim.payout
  paid = paid + claim.payout
  fire(claim, "pay")
end

function actions.rejected(claim)
  if not claim.appealed and random(1, 5) == 1 then
    claim.appealed = true
    claim.facts.risk = claim.facts.risk - 20
    fire(claim, "appeal")
  else
    fire(claim, "close")
  end
end

function actions.paid(claim) fire(claim, "close") end

-- claims arrive in batches and every open claim takes one step per day
local open, nextId, days = {}, 1, 0
local paths, routes, closed = {}, {}, 0

while closed < n do
  days = days + 1
  for _ = 1, 150 do
    if nextId <= n then
      open[#open + 1] = newClaim(nextId)
      nextId = nextId + 1
    end
  end
  local still = {}
  for _, claim in ipairs(open) do
    actions[claim.state](claim)
    if claim.state == "closed" then
      closed = closed + 1
      local path = table.concat(claim.history, ",")
      paths[path] = (paths[path] or 0) + 1
      local route = claim.facts.route .. "/" .. #claim.trace
      routes[route] = (routes[route] or 0) + 1
    else
      still[#still + 1] = claim
    end
  end
  open = still
end
assert(reserve == 0, "money left in reserve")

local function ranked(counts)
  local list = {}
  for key, count in pairs(counts) do list[#list + 1] = { key = key, count = count } end
  table.sort(list, function(a, b)
    if a.count ~= b.count then return a.count > b.count end
    return a.key < b.key
  end)
  return list
end

local byPath, byRoute = ranked(paths), ranked(routes)
local fired = {}
for _, rule in ipairs(engine.rules) do fired[#fired + 1] = string.format("%d", rule.fired) end

print(string.format("claims %d days %d paid %d paths %d routes %d", closed, days, paid, #byPath, #byRoute))
print("fired " .. table.concat(fired, " "))
for i = 1, 3 do print(string.format("%6d %s", byPath[i].count, byPath[i].key)) end
print(string.format("top route %s %d", byRoute[1].key, byRoute[1].count))
