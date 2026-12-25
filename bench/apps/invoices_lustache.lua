--@ other small=25
-- Prints invoices and a statement of accounts as HTML and plain text from Mustache templates: nested
-- sections, partials, inverted sections, a section that is a function, and escaped names.
-- Library: lustache 1.3 by Olivine Labs (MIT), from LuaRocks.

---------------------------------------------------------------------------------------------------
-- The library: lustache 1.3-1, https://luarocks.org/lustache-1.3-1.src.rock
--[==[
The MIT License

Copyright (c) 2012 Olivine Labs

Permission is hereby granted, free of charge, to any person obtaining
a copy of this software and associated documentation files (the
"Software"), to deal in the Software without restriction, including
without limitation the rights to use, copy, modify, merge, publish,
distribute, sublicense, and/or sell copies of the Software, and to
permit persons to whom the Software is furnished to do so, subject to
the following conditions:
 
The above copyright notice and this permission notice shall be
included in all copies or substantial portions of the Software.
 
THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE
LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION
WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
]==]
---------------------------------------------------------------------------------------------------

-- Each module of the library is a function here; this local function stands in for the real `require`.
local loaders, loaded = {}, {}
local function require(name)
  if loaded[name] == nil then
    if not loaders[name] then error("module '" .. name .. "' not found") end
    loaded[name] = loaders[name](name)
  end
  return loaded[name]
end

loaders["lustache.scanner"] = function(...)
local string_find, string_match, string_sub =
      string.find, string.match, string.sub

local scanner = {}

-- Returns `true` if the tail is empty (end of string).
function scanner:eos()
  return self.tail == ""
end

-- Tries to match the given regular expression at the current position.
-- Returns the matched text if it can match, `null` otherwise.
function scanner:scan(pattern)
  local match = string_match(self.tail, pattern)

  if match and string_find(self.tail, pattern) == 1 then
    self.tail = string_sub(self.tail, #match + 1)
    self.pos = self.pos + #match

    return match
  end
end

-- Skips all text until the given regular expression can be matched. Returns
-- the skipped string, which is the entire tail of this scanner if no match
-- can be made.
function scanner:scan_until(pattern)
  local match
  local pos = string_find(self.tail, pattern)

  if pos == nil then
    match = self.tail
    self.pos = self.pos + #self.tail
    self.tail = ""
  elseif pos == 1 then
    match = nil
  else
    match = string_sub(self.tail, 1, pos - 1)
    self.tail = string_sub(self.tail, pos)
    self.pos = self.pos + pos
  end

  return match
end

function scanner:new(str)
  local out = {
    str  = str,
    tail = str,
    pos  = 0
  }
  return setmetatable(out, { __index = self } )
end

return scanner
end

loaders["lustache.context"] = function(...)
local string_find, string_split, tostring, type =
      string.find, string.split, tostring, type

local context = {}

function context:clear_cache()
  self.cache = {}
end

function context:push(view)
  return self:new(view, self)
end

function context:lookup(name)
  local value = self.cache[name]

  if not value then
    if name == "." then
      value = self.view
    else
      local context = self

      while context do
        if string_find(name, ".") > 0 then
          local names = string_split(name, ".")
          local i = 0

          value = context.view

          if(type(value)) == "number" then
            value = tostring(value)
          end

          while value and i < #names do
            i = i + 1
            value = value[names[i]]
          end
        else
          value = context.view[name]
        end

        if value then
          break
        end

        context = context.parent
      end
    end

    self.cache[name] = value
  end

  return value
end

function context:new(view, parent)
  local out = {
    view   = view,
    parent = parent,
    cache  = {},
    magic  = "1235123123", --ohgodwhy
  }
  return setmetatable(out, { __index = self })
end

return context
end

loaders["lustache.renderer"] = function(...)
local Scanner  = require "lustache.scanner"
local Context  = require "lustache.context"

local error, ipairs, loadstring, pairs, setmetatable, tostring, type = 
      error, ipairs, loadstring, pairs, setmetatable, tostring, type 
local math_floor, math_max, string_find, string_gsub, string_split, string_sub, table_concat, table_insert, table_remove =
      math.floor, math.max, string.find, string.gsub, string.split, string.sub, table.concat, table.insert, table.remove

local patterns = {
  white = "%s*",
  space = "%s+",
  nonSpace = "%S",
  eq = "%s*=",
  curly = "%s*}",
  tag = "[#\\^/>{&=!]"
}

local html_escape_characters = {
  ["&"] = "&amp;",
  ["<"] = "&lt;",
  [">"] = "&gt;",
  ['"'] = "&quot;",
  ["'"] = "&#39;",
  ["/"] = "&#x2F;"
}

local function is_array(array)
  local max, n = 0, 0
  for k, _ in pairs(array) do
    if not (type(k) == "number" and k > 0 and math_floor(k) == k) then
      return false 
    end
    max = math_max(max, k)
    n = n + 1
  end
  return n == max
end

-- Low-level function that compiles the given `tokens` into a
-- function that accepts two arguments: a Context and a
-- Renderer.

local function compile_tokens(tokens)
  local subs = {}

  local function subrender(i, tokens)
    if not subs[i] then
      local fn = compile_tokens(tokens)
      subs[i] = function(ctx, rnd) return fn(ctx, rnd) end
    end
    return subs[i]
  end

  local function render(ctx, rnd)
    local buf = {}
    local token, section
    for i, token in ipairs(tokens) do
      local t = token.type
      buf[#buf+1] = 
        t == "#" and rnd:_section(
          token.value, ctx, subrender(i, token.tokens)
        ) or
        t == "^" and rnd:_inverted(
          token.value, ctx, subrender(i, token.tokens)
        ) or
        t == ">" and rnd:_partial(token.value, ctx) or
        (t == "{" or t == "&") and rnd:_name(token.value, ctx, false) or
        t == "name" and rnd:_name(token.value, ctx, true) or
        t == "text" and token.value or ""
    end
    return table_concat(buf)
  end
  return render
end

local function escape_tags(tags)
  return {
    string_gsub(tags[1], "%%", "%%%%").."%s*",
    "%s*"..string_gsub(tags[2], "%%", "%%%%"),
  }
end

local function nest_tokens(tokens)
  local tree = {}
  local collector = tree 
  local sections = {}
  local token, section

  for i,token in ipairs(tokens) do
    if token.type == "#" or token.type == "^" then
      token.tokens = {}
      sections[#sections+1] = token
      collector[#collector+1] = token
      collector = token.tokens
    elseif token.type == "/" then
      if #sections == 0 then
        error("Unopened section: "..token.value)
      end

      -- Make sure there are no open sections when we're done
      section = table_remove(sections, #sections)

      if not section.value == token.value then
        error("Unclosed section: "..section.value)
      end

      if #sections > 0 then
        collector = sections[#sections].tokens
      else
        collector = tree
      end
    else
      collector[#collector+1] = token
    end
  end

  section = table_remove(sections, #sections)

  if section then
    error("Unclosed section: "..section.value)
  end

  return tree
end

-- Combines the values of consecutive text tokens in the given `tokens` array
-- to a single token.
local function squash_tokens(tokens)
  local out, txt = {}, {}
  for _, v in ipairs(tokens) do
    if v.type == "text" then
      txt[#txt+1] = v.value
    else
      if #txt > 0 then
        out[#out+1] = { type = "text", value = table_concat(txt) }
        txt = {}
      end
      out[#out+1] = v
    end
  end
  if #txt > 0 then
    out[#out+1] = { type = "text", value = table_concat(txt) }
  end
  return out
end

local function make_context(view)
  if not view then return view end
  return view.magic == "1235123123" and view or Context:new(view)
end

local renderer = {}

function renderer:clear_cache()
  self.cache = {}
  self.partial_cache = {}
end

function renderer:compile(tokens, tags)
  tags = tags or self.tags
  if type(tokens) == "string" then
    tokens = self:parse(tokens, tags)
  end

  local fn = compile_tokens(tokens)

  return function(view)
    return fn(make_context(view), self)
  end
end

function renderer:compile_partial(name, tokens, tags)
  tags = tags or self.tags
  self.partial_cache[name] = self:compile(tokens, tags)
  return self.partial_cache[name]
end

function renderer:render(template, view, partials)
  if type(self) == "string" then
    error("Call mustache:render, not mustache.render!")
  end

  if partials then
    for name, body in pairs(partials) do
      self:compile_partial(name, body)
    end
  end

  if not template then
    return ""
  end

  local fn = self.cache[template]

  if not fn then
    fn = self:compile(template, self.tags)
    self.cache[template] = fn
  end

  return fn(view)
end

function renderer:_section(name, context, callback)
  local value = context:lookup(name)

  if type(value) == "table" then
    if is_array(value) then
      local buffer = ""

      for i,v in ipairs(value) do
        buffer = buffer .. callback(context:push(v), self)
      end

      return buffer
    end

    return callback(context:push(value), self)
  elseif type(value) == "function" then
    local section_text = callback(context, self)

    local scoped_render = function(template)
      return self:render(template, context)
    end

    return value(self, section_text, scoped_render) or ""
  else
    if value then
      return callback(context, self)
    end
  end

  return ""
end

function renderer:_inverted(name, context, callback)
  local value = context:lookup(name)

  -- From the spec: inverted sections may render text once based on the
  -- inverse value of the key. That is, they will be rendered if the key
  -- doesn't exist, is false, or is an empty list.

  if value == nil or value == false or (is_array(value) and #value == 0) then
    return callback(context, self)
  end

  return ""
end

function renderer:_partial(name, context)
  local fn = self.partial_cache[name]
  return fn and fn(context, self) or ""
end

function renderer:_name(name, context, escape)
  local value = context:lookup(name)

  if type(value) == "function" then
    value = value(context.view)
  end

  local str = value == nil and "" or value
  str = tostring(str)

  if escape then
    return string_gsub(str, '[&<>"\'/]', function(s) return html_escape_characters[s] end)
  end

  return str
end

-- Breaks up the given `template` string into a tree of token objects. If
-- `tags` is given here it must be an array with two string values: the
-- opening and closing tags used in the template (e.g. ["<%", "%>"]). Of
-- course, the default is to use mustaches (i.e. Mustache.tags).
function renderer:parse(template, tags)
  tags = tags or self.tags
  local tag_patterns = escape_tags(tags)
  local scanner = Scanner:new(template)
  local tokens = {} -- token buffer
  local spaces = {} -- indices of whitespace tokens on the current line
  local has_tag = false -- is there a {{tag} on the current line?
  local non_space = false -- is there a non-space char on the current line?

  -- Strips all whitespace tokens array for the current line if there was
  -- a {{#tag}} on it and otherwise only space

  local type, value, chr

  while not scanner:eos() do
    value = scanner:scan_until(tag_patterns[1])

    if value then
      for i = 1, #value do
        chr = string_sub(value,i,i)

        if string_find(chr, "%s+") then
          spaces[#spaces+1] = #tokens
        else
          non_space = true
        end

        tokens[#tokens+1] = { type = "text", value = chr }
      end
    end

    if not scanner:scan(tag_patterns[1]) then
      break
    end

    has_tag = true
    type = scanner:scan(patterns.tag) or "name"

    scanner:scan(patterns.white)

    if type == "=" then
      value = scanner:scan_until(patterns.eq)
      scanner:scan(patterns.eq)
      scanner:scan_until(tag_patterns[2])
    elseif type == "{" then
      local close_pattern = "%s*}"..tags[2]
      value = scanner:scan_until(close_pattern)
      scanner:scan(patterns.curly)
      scanner:scan_until(tag_patterns[2])
    else
      value = scanner:scan_until(tag_patterns[2])
    end

    if not scanner:scan(tag_patterns[2]) then
      error("Unclosed tag at " .. scanner.pos)
    end

    tokens[#tokens+1] = { type = type, value = value }

    if type == "name" or type == "{" or type == "&" then
      non_space = true --> what does this do?
    end

    if type == "=" then
      tags = string_split(value, patterns.space)
      tag_patterns = escape_tags(tags)
    end
  end

  return nest_tokens(squash_tokens(tokens))
end

function renderer:new()
  local out = { 
    cache         = {},
    partial_cache = {},
    tags          = {"{{", "}}"}
  }
  return setmetatable(out, { __index = self })
end

return renderer
end

loaders["lustache"] = function(...)
-- lustache: Lua mustache template parsing.
-- Copyright 2013 Olivine Labs, LLC <projects@olivinelabs.com>
-- MIT Licensed.

local string_gmatch = string.gmatch

function string.split(str, sep)
  local out = {}
  for m in string_gmatch(str, "[^"..sep.."]+") do out[#out+1] = m end
  return out
end

local lustache = {
  name     = "lustache",
  version  = "1.3-1",
  renderer = require("lustache.renderer"):new(),
}

return setmetatable(lustache, {
  __index = function(self, idx)
    if self.renderer[idx] then return self.renderer[idx] end
  end,
  __newindex = function(self, idx, val)
    if idx == "tags" then self.renderer.tags = val end
  end
})
end

---------------------------------------------------------------------------------------------------
-- The application
---------------------------------------------------------------------------------------------------

local lustache = require("lustache")

local N = tonumber(arg and arg[1]) or 4500

local seed = 31337
local function random(a, b)
  seed = (seed * 48271) % 2147483647
  return a + seed % (b - a + 1)
end

local page = [[
<!DOCTYPE html>
<html>
{{! the head is shared by all pages }}
{{>head}}
<body>
  <h1>Invoice {{number}}</h1>
  {{#customer}}
  <address>
    {{name}}<br>
    {{#address}}{{street}}, {{zip}} {{town}}{{/address}}
    {{^address}}<em>no address on file</em>{{/address}}
  </address>
  {{/customer}}
  <table class="items">
    {{#items}}
    <tr{{#odd}} class="odd"{{/odd}}><td>{{position}}</td><td>{{title}}</td><td>{{count}}</td><td>{{money}}</td></tr>
    {{#notes}}
    <tr><td></td><td colspan="3">{{.}}</td></tr>
    {{/notes}}
    {{/items}}
  </table>
  {{>totals}}
  {{#overdue}}<p class="late">{{days}} days late, {{customer.name}}!</p>{{/overdue}}
  {{^overdue}}<p>Thank you.</p>{{/overdue}}
  {{{footer}}}
</body>
</html>
]]

local partials = {
  head = [[<head><title>{{company.name}} - {{number}}</title></head>]],
  totals = [[
<dl>
    <dt>Net</dt><dd>{{net}}</dd>
    <dt>Tax</dt><dd>{{tax}}</dd>
    <dt>Total</dt><dd>{{#strong}}{{total}}{{/strong}}</dd>
  </dl>]],
}

local statement = [[
{{=<% %>=}}
Statement for <%&company.name%>
<%#groups%>
<%town%>:
<%#invoices%>
  <%number%>  <%&name%>  <%total%><%#open%> (open)<%/open%>
<%/invoices%>
  sum <%sum%>
<%/groups%>
]]

local function money(cents)
  local text = string.format("%d", math.floor(cents / 100))
  local count
  repeat
    text, count = text:gsub("^(%d+)(%d%d%d)", "%1,%2")
  until count == 0
  return text .. string.format(".%02d", cents % 100)
end

local titles = { "Screws <M4>", "Paint \"Sky & Sea\"", "Door handle", "Cable 3/4", "Kid's chair", "Work (hours)" }
local names = { "Smith & Sons", "L'Atelier", "Bauer <Export>", "Lindqvist", "Tanaka/Ito" }
local streets = { "Mill Road", "High Street", "Rue de l'Église", "Am Markt" }
local towns = { "Leeds", "Lyon", "Bonn", "Malmö" }

-- One table serves all invoices; the single invoice falls back on it through the context.
local company = { name = "Ironmonger's Ltd" }

local function strong(self, text)
  return "<b>" .. text .. "</b>"
end

local Invoice = {}
Invoice.__index = Invoice

function Invoice.new(number)
  local self = setmetatable({
    number = string.format("2024-%05d", number),
    company = company,
    strong = strong,
    footer = "<hr><small>VAT &amp; duties included</small>",
    items = {},
    cents = 0,
  }, Invoice)
  self.customer = { name = names[random(1, #names)] }
  self.town = towns[random(1, #towns)]
  if random(1, 5) > 1 then
    self.customer.address = {
      street = streets[random(1, #streets)] .. " " .. random(1, 99),
      zip = string.format("%05d", random(1000, 99999)),
      town = self.town,
    }
  end
  for _ = 1, random(1, 7) do self:add_item() end
  local tax = math.floor(self.cents * 19 / 100)
  self.gross = self.cents + tax
  self.net, self.tax, self.total = money(self.cents), money(tax), money(self.gross)
  if random(1, 4) == 1 then
    self.overdue = { days = random(3, 90) }
  end
  self.open = self.overdue ~= nil
  return self
end

function Invoice:add_item()
  local position = #self.items + 1
  local count, price = random(1, 20), random(50, 90000)
  local item = {
    position = position,
    title = titles[random(1, #titles)],
    count = count,
    odd = position % 2 == 1,
    money = function(view) return money(view.count * price) end,
    notes = {},
  }
  for i = 1, random(0, 2) do
    item.notes[i] = "delivered in part " .. i .. " & checked"
  end
  self.cents = self.cents + count * price
  self.items[position] = item
end

local function unescape(text)
  local entities = { amp = "&", lt = "<", gt = ">", quot = '"', ["#39"] = "'", ["#x2F"] = "/" }
  return (text:gsub("&([#%w]+);", entities))
end

local function to_cents(text)
  return tonumber((text:gsub("[.,]", "")))
end

local checksum = 0
local function add_to_checksum(text)
  for i = 1, #text, 7 do
    checksum = (checksum * 33 + text:byte(i)) % 16777213
  end
end

local by_town = {}
for _, town in ipairs(towns) do by_town[town] = { town = town, invoices = {}, cents = 0 } end

local bytes, rows, late, grand = 0, 0, 0, 0
for i = 1, N do
  local invoice = Invoice.new(i)
  local html = lustache:render(page, invoice, i == 1 and partials or nil)

  -- Read the page again: the rows have to add up to what the totals say.
  local net = 0
  for amount in html:gmatch("<td>([%d,]+%.%d%d)</td></tr>") do
    net = net + to_cents(amount)
    rows = rows + 1
  end
  local total = html:match("<b>([%d.,]+)</b>")
  if net ~= invoice.cents or to_cents(total) ~= invoice.gross then
    error("wrong amounts on invoice " .. invoice.number)
  end
  if unescape(html:match("<address>%s*(.-)<br>")) ~= invoice.customer.name then
    error("wrong name on invoice " .. invoice.number)
  end
  if html:find("class=\"late\"", 1, true) then late = late + 1 end
  bytes = bytes + #html
  add_to_checksum(html)

  local group = by_town[invoice.town]
  group.cents = group.cents + invoice.gross
  group.invoices[#group.invoices + 1] = {
    number = invoice.number, name = invoice.customer.name, total = invoice.total, open = invoice.open,
  }
  grand = grand + invoice.gross
end

local groups = {}
for _, town in ipairs(towns) do
  local group = by_town[town]
  group.sum = money(group.cents)
  groups[#groups + 1] = group
end
local text = lustache:render(statement, { company = company, groups = groups })
local open, sum = 0, 0
for line in text:gmatch("[^\n]+") do
  if line:find("(open)", 1, true) then open = open + 1 end
  local amount = line:match("^%s+sum ([%d.,]+)$")
  if amount then sum = sum + to_cents(amount) end
end
if open ~= late or sum ~= grand then error("the statement does not agree with the invoices") end
add_to_checksum(text)

print(string.format("%d invoices, %d rows, %d bytes of HTML", N, rows, bytes))
print(string.format("total %s, %d open, statement of %d bytes, checksum %d", money(grand), open, #text, checksum))
