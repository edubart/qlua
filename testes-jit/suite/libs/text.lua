-- Text programs: a Markdown translator, an XML parser with a DOM, a template
-- engine that compiles templates to Lua
package.path = "../_vendor/markdown/?.lua;../_vendor/slaxml/?.lua;../_vendor/etlua/?.lua;" .. package.path

local markdown = require "markdown"
local doc = [[
Title of the *page*
===================

A paragraph with **strong** text, `code <b>`, an auto link <http://example.com/?a=1&b=2>
and a [link](http://example.com "The title") and [another][ref] one.  
A hard break, AT&T, 4 < 5, and &copy; stays.

[ref]: http://example.org/x_y_z  'Reference'

* one
* two with `x*y`

    continued paragraph

* three
    1. nested
    2. list
       more

> A quote
> with two lines
>
> > nested quote

    code block <tag>
    	with a tab

![image](/a.png "alt") and \*escaped\* _emphasis_ __bold__

<div>
*not touched*
</div>

***

Header 2
--------

### Header 3 ###
1986\. A great year
]]
local html = markdown(doc)
print(html)
for i = 1, 20 do assert(markdown(doc:rep(i % 3 + 1)):sub(1, 40) == html:sub(1, 40)) end

local slaxml = require "slaxdom"
local xml = {[[<?xml version="1.0" encoding="UTF-8"?>
<!-- a comment -->
<cat:alog xmlns="urn:d" xmlns:cat="urn:cat" count="3">]]}
for i = 1, 60 do
  xml[#xml + 1] = ([[<item id="%d" cat:kind='k%d'>Name &amp; %d &#x41;&#66;<sub/><![CDATA[<raw & %d>]]):format(i, i % 4, i, i) .. "]]></item>"
end
xml[#xml + 1] = "</cat:alog>"
xml = table.concat(xml, "\n")
local function tree(el, d)
  local out = {("  "):rep(d) .. (el.nsPrefix and el.nsPrefix .. ":" or "") .. el.name}
  for _, a in ipairs(el.attr) do out[#out + 1] = (a.nsPrefix or "-") .. ":" .. a.name .. "=" .. a.value .. "/" .. (a.nsURI or "") end
  print(table.concat(out, " "))
  for _, k in ipairs(el.kids) do
    if k.type == "element" then tree(k, d + 1) else print(("  "):rep(d + 1) .. k.type .. " " .. ("%q"):format(k.value)) end
  end
end
for _, opt in ipairs{{}, {simple = true}, {stripWhitespace = true}} do
  local dom = slaxml:dom(xml, opt)
  print(#dom.kids)
  local s = slaxml:xml(opt.simple and dom.kids[3] or dom, {sort = true})
  print(#s, s:sub(1, 300))
end
tree(slaxml:dom(xml:gsub("<item id=\"[%d]%d.-</item>\n", ""), {stripWhitespace = true}).root, 0)
print(pcall(slaxml.dom, slaxml, "<a><b></a>"))
print(pcall(slaxml.dom, slaxml, "<a x=1/>"))

local etlua = require "etlua"
local page = assert(etlua.compile([[
<h1><%= title %></h1>
<% for i, row in ipairs(rows) do %>
  <li class="<%= i % 2 == 0 and "even" or "odd" %>"><%= row.name %>: <%- row.html %></li>
<% if row.sub then -%>
<%   for _, s in ipairs(row.sub) do -%>
 (<%= s %>)
<%   end -%>
<% end %>
<% end %>
]]))
local rows = {}
for i = 1, 5 do rows[i] = {name = "n<" .. i .. ">", html = "<b>" .. i .. "</b>", sub = i % 2 == 1 and {i, i * 2} or nil} end
print(page{title = "Tom & \"Jerry\"", rows = rows})
local n = 0
for i = 1, 200 do n = n + #page{title = i, rows = rows} end
print(n)
for _, bad in ipairs{"<% if x then %>", "hello <%= 'a' ", "<%= x..nil %>", "a\nb\n<% error('boom') %>", "<% ) %>"} do
  local f, err = etlua.compile(bad)
  if f then print(pcall(f, {})) else print(f, err) end
end
