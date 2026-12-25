--@ other small=600
-- A pizza-shop chat bot: normalises what people type (case, punctuation, synonyms, typos), finds
-- the intent, fills order slots over several turns and answers from templates. N is the message count.
local n = tonumber(arg and arg[1]) or 60000

local lower, gsub, format = string.lower, string.gsub, string.format

local seed = 8675309
local function rand(k)
  seed = (seed * 16807) % 2147483647
  return (seed % k) + 1
end
local function choose(list) return list[rand(#list)] end

--------------------------------------------------------------- language

local VOCAB = {
  "margherita", "pepperoni", "hawaiian", "veggie", "pizza", "small", "medium", "large",
  "order", "cancel", "status", "menu", "price", "hello", "thanks", "bye", "yes", "no",
  "want", "deliver", "street", "avenue", "road", "please", "where", "much",
}
local SYNONYMS = {
  hi = "hello", hey = "hello", howdy = "hello", thx = "thanks", cheers = "thanks", goodbye = "bye",
  yeah = "yes", yep = "yes", sure = "yes", nope = "no", nah = "no", big = "large", huge = "large",
  little = "small", regular = "medium", margarita = "margherita", vegetarian = "veggie",
  cost = "price", abort = "cancel", like = "want", gimme = "want", st = "street", ave = "avenue",
}
local NUMBERS = { one = 1, a = 1, two = 2, three = 3, four = 4, five = 5 }

local known = {}
for _, w in ipairs(VOCAB) do known[w] = true end

local function distance(a, b)
  local row = {}
  for j = 0, #b do row[j] = j end
  for i = 1, #a do
    local diag = row[0]
    row[0] = i
    local ca = a:sub(i, i)
    for j = 1, #b do
      local cost = ca == b:sub(j, j) and 0 or 1
      local best = diag + cost
      if row[j] + 1 < best then best = row[j] + 1 end
      if row[j - 1] + 1 < best then best = row[j - 1] + 1 end
      diag, row[j] = row[j], best
    end
  end
  return row[#b]
end

local corrections = 0
local memo = {}
local function correct(word)
  if known[word] or #word < 4 or word:find("%d") then return word end
  local hit = memo[word]
  if hit == nil then
    hit = false
    for _, v in ipairs(VOCAB) do
      if math.abs(#v - #word) <= 1 and distance(word, v) == 1 then
        hit = v
        break
      end
    end
    memo[word] = hit
  end
  if hit then
    corrections = corrections + 1
    return hit
  end
  return word
end

local function tokens(text)
  local list = {}
  text = gsub(lower(text), "[^%w%s#]", " ")
  for w in text:gmatch("%S+") do
    list[#list + 1] = correct(SYNONYMS[w] or w)
  end
  return list
end

--------------------------------------------------------------- intents

local INTENTS = {
  { name = "cancel",  words = { cancel = 5 } },
  { name = "status",  words = { status = 4, where = 3 } },
  { name = "price",   words = { price = 4, much = 3, menu = 3 } },
  { name = "order",   words = { order = 3, want = 3, pizza = 2, margherita = 2, pepperoni = 2, hawaiian = 2, veggie = 2 } },
  { name = "confirm", words = { yes = 3 } },
  { name = "deny",    words = { no = 3 } },
  { name = "greet",   words = { hello = 2 } },
  { name = "thank",   words = { thanks = 2 } },
  { name = "leave",   words = { bye = 2 } },
}

local function classify(words)
  local best, score = "unknown", 0
  for _, intent in ipairs(INTENTS) do
    local s = 0
    for _, w in ipairs(words) do s = s + (intent.words[w] or 0) end
    if s > score then best, score = intent.name, s end
  end
  return best
end

local PIZZAS = { margherita = 800, pepperoni = 950, hawaiian = 1000, veggie = 900 }
local SIZES = { small = 80, medium = 100, large = 135 }
local KINDS = { "margherita", "pepperoni", "hawaiian", "veggie" }

local function extract(words, text, slots)
  local count
  for i, w in ipairs(words) do
    if PIZZAS[w] then
      slots.kind = w
    elseif SIZES[w] then
      slots.size = w
    elseif NUMBERS[w] then
      count = NUMBERS[w]
    elseif w:match("^%d$") then
      count = tonumber(w)
    end
  end
  if count then slots.count = count end
  local number, name = text:match("(%d+)%s+(%u%a+)%s+[SsAaRr]")
  if number then slots.address = number .. " " .. name end
end

--------------------------------------------------------------- dialogue

local function fill(template, values)
  return (gsub(template, "{(%w+)}", function(key) return tostring(values[key]) end))
end

local orders, nextOrder, revenue = {}, 100, 0

local function price(slots)
  return math.floor(PIZZAS[slots.kind] * SIZES[slots.size] / 100) * slots.count
end

local QUESTIONS = {
  { "kind", "Which pizza would you like?" },
  { "size", "What size: small, medium or large?" },
  { "count", "How many {kind} pizzas?" },
  { "address", "Where should we deliver?" },
}

local function progress(session)
  local slots = session.slots
  for _, q in ipairs(QUESTIONS) do
    if not slots[q[1]] then
      session.asked = q[1]
      return fill(q[2], slots)
    end
  end
  session.asked = "confirm"
  slots.total = format("%.2f", price(slots) / 100)
  return fill("{count} x {size} {kind} to {address} for ${total}. Confirm?", slots)
end

local handlers = {
  greet = function(s) return "Hello " .. s.user .. "! What can I get you?" end,
  thank = function() return "You're welcome." end,
  leave = function(s) s.slots, s.asked = {}, nil; return "Bye!" end,
  price = function()
    local out = {}
    for i, k in ipairs(KINDS) do out[i] = format("%s $%.2f", k, PIZZAS[k] / 100) end
    return "Menu: " .. table.concat(out, ", ")
  end,
  order = function(s) return progress(s) end,
  confirm = function(s)
    if s.asked ~= "confirm" then return progress(s) end
    nextOrder = nextOrder + 1
    local value = price(s.slots)
    revenue = revenue + value
    orders[nextOrder] = { user = s.user, value = value, age = 0 }
    s.last = nextOrder
    s.slots, s.asked = {}, nil
    return "Order #" .. nextOrder .. " placed."
  end,
  deny = function(s) s.slots, s.asked = {}, nil; return "No problem, let's start over." end,
  cancel = function(s)
    local o = s.last and orders[s.last]
    if o and o.age < 6 then
      orders[s.last] = nil
      revenue = revenue - o.value
      s.last = nil
      return "Cancelled."
    end
    s.slots, s.asked = {}, nil
    return "Nothing to cancel."
  end,
  status = function(s)
    local o = s.last and orders[s.last]
    if not o then return "You have no open order." end
    local stage = o.age < 4 and "in the oven" or (o.age < 10 and "on the way" or "delivered")
    return format("Order #%d is %s.", s.last, stage)
  end,
}

local function respond(session, text)
  local words = tokens(text)
  local intent = classify(words)
  extract(words, text, session.slots)
  if intent == "unknown" and session.asked and session.asked ~= "confirm" then intent = "order" end
  local handler = handlers[intent]
  local answer = handler and handler(session) or "Sorry, I did not understand that."
  if session.last and orders[session.last] then orders[session.last].age = orders[session.last].age + 1 end
  return intent, answer
end

--------------------------------------------------------------- simulated customers

local SAYINGS = {
  greet = { "hi", "Hello there!", "hey bot", "Howdy." },
  order = { "I want a pizza", "gimme two large pepperoni please", "can I order a margarita?", "I'd like 3 vegetarian pizzas", "one hawaiian, huge" },
  kind = { "pepperoni", "the margherita", "hawaiian please", "veggie I guess" },
  size = { "large", "small one", "regular size", "big!" },
  count = { "two", "just one", "4", "three of them" },
  address = { "12 Baker Street", "deliver to 7 Elm Ave", "221 Abbey Road please", "99 Oak St" },
  confirm = { "yes", "yeah", "sure, do it", "yep", "nah" },
  other = { "where is my pizza?", "what's the status", "how much is it", "show me the menu", "cancel that", "thanks!", "goodbye", "what is the weather", "lol" },
}

local function typo(text)
  if #text < 6 or rand(6) > 1 then return text end
  local at = rand(#text - 2) + 1
  if rand(2) == 1 then return text:sub(1, at - 1) .. text:sub(at + 1) end
  return text:sub(1, at) .. text:sub(at, at) .. text:sub(at + 1)
end

local sessions = {}
for i = 1, 25 do sessions[i] = { user = "guest" .. i, slots = {} } end

local tally, chars, hash = {}, 0, 0
for i = 1, n do
  local s = choose(sessions)
  local say
  if rand(10) <= 2 then
    say = choose(SAYINGS.other)
  elseif s.asked then
    say = choose(SAYINGS[s.asked])
  elseif rand(3) == 1 then
    say = choose(SAYINGS.greet)
  else
    say = choose(SAYINGS.order)
  end
  local intent, answer = respond(s, typo(say))
  tally[intent] = (tally[intent] or 0) + 1
  chars = chars + #answer
  for j = 1, #answer, 3 do hash = (hash * 33 + answer:byte(j)) % 1000000007 end
end

local parts = {}
for _, intent in ipairs(INTENTS) do parts[#parts + 1] = intent.name .. " " .. format("%d", tally[intent.name] or 0) end
parts[#parts + 1] = "unknown " .. format("%d", tally.unknown or 0)
print(table.concat(parts, ", "))
print(format("orders placed %d revenue %.2f corrections %d", nextOrder - 100, revenue / 100, corrections))
print(format("reply chars %d hash %d", chars, hash))
