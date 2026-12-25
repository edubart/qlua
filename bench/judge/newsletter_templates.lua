--@ other small=591
-- A small text template engine (variables, filters, if/else, each) compiled to
-- closures, used to produce personalised newsletters.

local COPIES = tonumber(arg and arg[1]) or 34000

local filters = {}
function filters.upper(s) return s:upper() end
function filters.title(s)
  return (s:gsub("(%a)(%w*)", function(a, b) return a:upper() .. b:lower() end))
end
function filters.money(n) return string.format("$%d.%02d", math.floor(n / 100), n % 100) end
function filters.trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
function filters.shorten(s, n)
  n = tonumber(n)
  if #s <= n then return s end
  return s:sub(1, n - 3) .. "..."
end
function filters.escape(s)
  return (s:gsub("[<>&]", { ["<"] = "&lt;", [">"] = "&gt;", ["&"] = "&amp;" }))
end

local function lookup(path)
  local keys = {}
  for k in path:gmatch("[^%.]+") do keys[#keys + 1] = k end
  return function(scope)
    local s = scope
    while s and s.vars[keys[1]] == nil do s = s.parent end
    local v = s and s.vars[keys[1]]
    for i = 2, #keys do
      if type(v) ~= "table" then return nil end
      v = v[keys[i]]
    end
    return v
  end
end

local function compileExpression(source)
  local name, rest = source:match("^%s*([%w_%.]+)%s*(.*)$")
  if not name then error("bad expression: " .. source, 0) end
  local value = lookup(name)
  local steps = {}
  for fname, param in rest:gmatch("|%s*(%a+):?(%w*)") do
    local f = filters[fname]
    if not f then error("unknown filter " .. fname, 0) end
    steps[#steps + 1] = { f = f, param = param }
  end
  return function(scope)
    local v = value(scope)
    if v == nil then return "" end
    for _, st in ipairs(steps) do v = st.f(v, st.param) end
    return tostring(v)
  end
end

local function sequence(parts)
  return function(scope, out)
    for i = 1, #parts do parts[i](scope, out) end
  end
end

local function compile(text)
  local pos = 1
  local function block(...)
    local stops, parts = { ... }, {}
    while true do
      local s, e, kind, body = text:find("{([{%%])%s*(.-)%s*[}%%]}", pos)
      local literal = text:sub(pos, (s or #text + 1) - 1)
      if literal ~= "" then
        parts[#parts + 1] = function(_, out) out[#out + 1] = literal end
      end
      if not s then
        if #stops > 0 then error("missing " .. table.concat(stops, "/"), 0) end
        return sequence(parts)
      end
      pos = e + 1
      if kind == "{" then
        local expr = compileExpression(body)
        parts[#parts + 1] = function(scope, out) out[#out + 1] = expr(scope) end
      else
        local word, rest = body:match("^(%a+)%s*(.*)$")
        for _, stop in ipairs(stops) do
          if word == stop then return sequence(parts), word end
        end
        if word == "if" then
          local cond = lookup(rest)
          local yes, ended = block("else", "end")
          local no = ended == "else" and block("end") or nil
          parts[#parts + 1] = function(scope, out)
            if cond(scope) then yes(scope, out) elseif no then no(scope, out) end
          end
        elseif word == "each" then
          local var, list = rest:match("^(%w+)%s+in%s+([%w_%.]+)$")
          local items, inner = lookup(list), block("end")
          parts[#parts + 1] = function(scope, out)
            for i, item in ipairs(items(scope) or {}) do
              inner({ parent = scope, vars = { [var] = item, index = i } }, out)
            end
          end
        else
          error("unknown tag " .. tostring(word), 0)
        end
      end
    end
  end
  local run = block()
  return function(vars)
    local out = {}
    run({ vars = vars }, out)
    return table.concat(out)
  end
end

local letter = compile([[
Dear {{ user.name | title }},
{% if user.vip %}As a {{ user.level | upper }} member you get free delivery.
{% else %}Collect {{ missing }} more points to become a member.
{% end %}This week for {{ user.city | trim | title }}:
{% each offer in offers %}  {{ index }}. {{ offer.title | shorten:18 | escape }} {{ offer.price | money }}{% if offer.last %} (last days!){% end %}

{% end %}
Regards, {{ shop.name }} & {{ shop.owner | upper }}
]])

local broken = { "{% if x %}never closed", "{{ a | explode }}", "{% loop %}{% end %}", "{{ }}" }
local messages = {}
for _, src in ipairs(broken) do
  local ok, err = pcall(compile, src)
  messages[#messages + 1] = ok and "fine?" or err
end

local names = { "ada LOVELACE", "grace hopper", "edsger dijkstra", "barbara liskov", "tony hoare" }
local cities = { "  lisbon ", "rio de janeiro", " oslo", "new york  " }
local goods = { "Salt & pepper mill", "Reading lamp <tall>", "Tea towel", "Cast iron frying pan", "Umbrella" }

local size, hash, sample = 0, 0, nil
for i = 1, COPIES do
  local offers = {}
  for k = 1, 2 + i % 4 do
    local g = (i * 3 + k) % #goods + 1
    offers[k] = { title = goods[g], price = g * 499 + (i % 90) * 5, last = (i + k) % 5 == 0 }
  end
  local text = letter({
    user = { name = names[i % #names + 1], vip = i % 3 == 0, level = i % 2 == 0 and "gold" or "silver", city = cities[i % #cities + 1] },
    missing = 100 - i % 100, offers = offers, shop = { name = "Corner Store", owner = "Mia" },
  })
  size = size + #text
  hash = (hash * 131 + text:byte(i % #text + 1) + #text) % 1000000007
  sample = text
end
print("errors: " .. table.concat(messages, "; "))
print(sample:match("^[^\n]*") .. " ... " .. sample:match("Regards[^\n]*"))
print(string.format("letters %d bytes %d hash %d", COPIES, size, hash))
