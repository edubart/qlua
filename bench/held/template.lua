-- A small string-template engine. Templates contain {{name}} and
-- {{name|filter}} substitutions and {{#list}}...{{/list}} sections that
-- repeat for each element of a list. A template is compiled once with
-- string patterns into a list of parts, then rendered many times against
-- data tables with string.format and concatenation.

local N = tonumber(arg and arg[1]) or 28

local format = string.format

local filters = {
  upper = string.upper,
  lower = string.lower,
  money = function(v) return format("$%.2f", v) end,
  int = function(v) return format("%d", v) end,
  pad = function(v) return format("%-12s", v) end,
  html = function(v)
    return (tostring(v):gsub("[<>&\"]", {
      ["<"] = "&lt;", [">"] = "&gt;", ["&"] = "&amp;", ['"'] = "&quot;",
    }))
  end,
}

-- Compile a template string into a list of parts:
--   a string (literal text), {var = name, filter = f}, or
--   {section = name, body = <parts>}.
local function compile(src)
  local parts = {}
  local pos = 1
  while true do
    local s, e, tag = src:find("{{(.-)}}", pos)
    if not s then
      if pos <= #src then parts[#parts + 1] = src:sub(pos) end
      return parts
    end
    if s > pos then parts[#parts + 1] = src:sub(pos, s - 1) end
    tag = tag:gsub("^%s+", ""):gsub("%s+$", "")
    local section = tag:match("^#(%w+)$")
    if section then
      local close = "{{/" .. section .. "}}"
      local cs, ce = src:find(close, e + 1, true)
      if not cs then error("unclosed section " .. section) end
      parts[#parts + 1] = { section = section, body = compile(src:sub(e + 1, cs - 1)) }
      pos = ce + 1
    else
      local name, filter = tag:match("^([%w_%.]+)|?(%w*)$")
      if not name then error("bad tag '" .. tag .. "'") end
      local f = nil
      if filter ~= "" then
        f = filters[filter]
        if not f then error("unknown filter " .. filter) end
      end
      parts[#parts + 1] = { var = name, filter = f }
      pos = e + 1
    end
  end
end

-- Look up a dotted name ("item.price") in a chain of scopes.
local function lookup(scopes, name)
  for i = #scopes, 1, -1 do
    local v = scopes[i]
    for key in name:gmatch("[^%.]+") do
      if type(v) ~= "table" then v = nil; break end
      v = v[key]
    end
    if v ~= nil then return v end
  end
  return ""
end

local function render(parts, scopes, out)
  for i = 1, #parts do
    local p = parts[i]
    if type(p) == "string" then
      out[#out + 1] = p
    elseif p.var then
      local v = lookup(scopes, p.var)
      if p.filter then
        v = p.filter(v)
      elseif type(v) == "number" then
        v = format("%d", v)
      end
      out[#out + 1] = v
    else
      local list = lookup(scopes, p.section)
      if type(list) == "table" then
        for j = 1, #list do
          scopes[#scopes + 1] = list[j]
          scopes[#scopes + 1] = { index = j }
          render(p.body, scopes, out)
          scopes[#scopes] = nil
          scopes[#scopes] = nil
        end
      end
    end
  end
  return out
end

local function expand(parts, data)
  return table.concat(render(parts, { data }, {}))
end

-- Self-test with a known answer.
do
  local t = compile("Hi {{ name|upper }}! {{#xs}}[{{index}}:{{v}}]{{/xs}} {{a.b}}")
  local got = expand(t, { name = "bob", xs = { { v = "p" }, { v = "q" } }, a = { b = 7 } })
  if got ~= "Hi BOB! [1:p][2:q] 7" then error("template self-test: " .. got) end
end

local INVOICE_SRC = [[
<h1>Invoice {{number|int}} for {{customer.name|html}}</h1>
<p>{{customer.city|upper}}, {{customer.country}}</p>
<table>
{{#items}}<tr><td>{{index}}</td><td>{{name|pad}}</td><td>{{qty|int}}</td><td>{{price|money}}</td><td>{{total|money}}</td></tr>
{{/items}}</table>
<p>Total: {{grand|money}} ({{status|lower}})</p>
]]

local seed = 99
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

local names = { "Ada", "Brian & Co", "Carla", "Dmitri <dev>", "Eve", "Farouk" }
local cities = { "Lisbon", "Osaka", "Quito", "Tromso", "Accra" }
local goods = { "bolt", "nut", "washer", "gear", "spring", "cable", "lamp" }

local function make_invoice(k)
  local items = {}
  local grand = 0
  for i = 1, 3 + rand(8) do
    local qty = 1 + rand(20)
    local price = (50 + rand(5000)) / 100
    local total = qty * price
    grand = grand + total
    items[i] = { name = goods[1 + rand(#goods)], qty = qty, price = price, total = total }
  end
  return {
    number = k,
    customer = {
      name = names[1 + rand(#names)],
      city = cities[1 + rand(#cities)],
      country = "Somewhere",
    },
    items = items,
    grand = grand,
    status = (rand(3) == 0) and "PAID" or "Open",
  }
end

local total_len, checksum = 0, 0
for round = 1, N do
  -- Compile once per round, as an application reloading its templates would.
  local invoice = compile(INVOICE_SRC)
  for k = 1, 400 do
    local text = expand(invoice, make_invoice(round * 1000 + k))
    total_len = total_len + #text
    for j = 1, #text, 17 do
      checksum = (checksum * 31 + text:byte(j)) % 1000000007
    end
  end
end

print(string.format("template bytes=%d checksum=%d", total_len, checksum))
