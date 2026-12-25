--@ other small=25
-- Converts Markdown to HTML with string patterns: headings, paragraphs, lists,
-- quotes, code blocks, tables, emphasis, code spans, links. The documents are
-- generated, and the elements in the HTML are compared with what was put in.

local sections = tonumber(arg and arg[1]) or 3500
local format, gsub, match = string.format, string.gsub, string.match

local function escape(s)
  return (gsub(s, "[&<>\"]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;" }))
end

local function inline(text)
  local spans = {}
  -- code spans are taken out first, nothing inside them is markup
  text = gsub(text, "`([^`]+)`", function(code)
    spans[#spans + 1] = "<code>" .. escape(code) .. "</code>"
    return "\1" .. #spans .. "\1"
  end)
  text = escape(text)
  text = gsub(text, "!%[([^%]]*)%]%(([^%s)]+)%)", '<img src="%2" alt="%1">')
  text = gsub(text, "%[([^%]]+)%]%(([^%s)]+)%)", '<a href="%2">%1</a>')
  text = gsub(text, "%*%*(.-)%*%*", "<strong>%1</strong>")
  text = gsub(text, "%*(.-)%*", "<em>%1</em>")
  return (gsub(text, "\1(%d+)\1", function(i) return spans[tonumber(i)] end))
end

local function slug(title)
  return (title:lower():gsub("[^%w]+", "-"):gsub("^%-+", ""):gsub("%-+$", ""))
end

local function convert(source)
  local out, lines = {}, {}
  for line in gsub(source, "\r\n", "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
  local toc = {}
  local i = 1

  local function emit(...) out[#out + 1] = format(...) end

  local function cells(row, tag)
    local parts = {}
    for cell in row:gmatch("|%s*([^|]-)%s*%f[|]") do
      parts[#parts + 1] = "<" .. tag .. ">" .. inline(cell) .. "</" .. tag .. ">"
    end
    return table.concat(parts)
  end

  while i <= #lines do
    local line = lines[i]
    local level, title = match(line, "^(#+)%s+(.-)%s*#*$")
    if level then
      local id = slug(title)
      toc[#toc + 1] = { level = #level, id = id, title = title }
      emit('<h%d id="%s">%s</h%d>', #level, id, inline(title), #level)
      i = i + 1
    elseif match(line, "^```") then
      local language = match(line, "^```(%w*)")
      local code = {}
      i = i + 1
      while lines[i] and not match(lines[i], "^```") do
        code[#code + 1] = escape(lines[i])
        i = i + 1
      end
      i = i + 1
      emit('<pre><code class="%s">%s\n</code></pre>', language, table.concat(code, "\n"))
    elseif match(line, "^[-*]%s") or match(line, "^%d+%.%s") then
      local ordered = match(line, "^%d") ~= nil
      local pattern = ordered and "^%d+%.%s+(.*)" or "^[-*]%s+(.*)"
      emit(ordered and "<ol>" or "<ul>")
      local item = match(line, pattern)
      while item do
        i = i + 1
        while lines[i] and match(lines[i], "^%s%s+%S") do   -- continuation line
          item = item .. " " .. match(lines[i], "^%s+(.*)")
          i = i + 1
        end
        emit("<li>%s</li>", inline(item))
        item = lines[i] and match(lines[i], pattern)
      end
      emit(ordered and "</ol>" or "</ul>")
    elseif match(line, "^>") then
      local quote = {}
      while lines[i] and match(lines[i], "^>") do
        quote[#quote + 1] = match(lines[i], "^>%s?(.*)")
        i = i + 1
      end
      emit("<blockquote><p>%s</p></blockquote>", inline(table.concat(quote, " ")))
    elseif match(line, "^|") then
      emit("<table><tr>%s</tr>", cells(line, "th"))
      i = i + 2
      while lines[i] and match(lines[i], "^|") do
        emit("<tr>%s</tr>", cells(lines[i], "td"))
        i = i + 1
      end
      emit("</table>")
    elseif match(line, "^%s*$") then
      i = i + 1
    else
      local paragraph = {}
      while lines[i] and match(lines[i], "^[^#>|`%s]") do
        paragraph[#paragraph + 1] = lines[i]
        i = i + 1
      end
      emit("<p>%s</p>", inline(table.concat(paragraph, "\n")))
    end
  end
  return table.concat(out, "\n"), toc
end

-- Generated documents -------------------------------------------------------------

local seed = 1066
local function rnd(k)
  seed = seed * 16807 % 2147483647
  return seed % k + 1
end

local vocabulary = {}
for w in ([[the a parser reads each line and keeps state until block ends then
  text goes through several patterns which replace markup by tags for browser
  R&D x<y "quoted" tables, lists; numbers 42 long words internationalisation]]):gmatch("%S+") do
  vocabulary[#vocabulary + 1] = w
end

local expected = { h1 = 0, h2 = 0, strong = 0, em = 0, code = 0, a = 0, li = 0, td = 0, pre = 0, blockquote = 0 }
local function put(tag, s)
  expected[tag] = expected[tag] + 1
  return s
end

local function words(count)
  local t = {}
  for i = 1, count do
    local w = vocabulary[rnd(#vocabulary)]
    local kind = rnd(20)
    if kind == 1 then w = put("strong", "**" .. w .. "**")
    elseif kind == 2 then w = put("em", "*" .. w .. " " .. w .. "*")
    elseif kind == 3 then w = put("code", "`if a<b then *p = " .. w .. "`")
    elseif kind == 4 then w = put("a", "[" .. w .. "](http://example.org/?q=" .. i .. ")")
    end
    t[i] = w
  end
  return "So " .. table.concat(t, " ")
end

local blocks = {
  function() return words(12) .. "\n" .. words(12) .. "\n" .. words(8) end,
  function()
    local t = {}
    for i = 1, 2 + rnd(4) do t[i] = put("li", "- " .. words(5) .. "\n  " .. words(3)) end
    return table.concat(t, "\n")
  end,
  function()
    local t = {}
    for i = 1, 2 + rnd(4) do t[i] = put("li", i .. ". " .. words(6)) end
    return table.concat(t, "\n")
  end,
  function() return put("blockquote", "> " .. words(9) .. "\n> " .. words(9)) end,
  function()
    expected.code = expected.code + 1
    return put("pre", "```lua\nfor i = 1, #t do\n  if t[i] < 0 then *nothing* end\nend\n```")
  end,
  function()
    local t = { "| name | value |", "|------|-------|" }
    for i = 1, 1 + rnd(4) do
      t[#t + 1] = put("td", "| ") .. words(2) .. put("td", " | ") .. i .. " |"
    end
    return table.concat(t, "\n")
  end,
}

local found, bytes, hash, entries = {}, 0, 0, 0
local left = sections
while left > 0 do
  local count = math.min(left, 20)
  left = left - count
  local parts = { put("h1", "# Document " .. left) }
  for s = 1, count do
    parts[#parts + 1] = put("h2", "## Section " .. s .. ": R&D, notes ##")
    for _ = 1, 4 do parts[#parts + 1] = blocks[rnd(#blocks)]() end
  end
  local html, toc = convert(table.concat(parts, "\n\n") .. "\n")
  entries = entries + #toc
  bytes = bytes + #html
  local open = {}
  for closing, tag in html:gmatch("<(/?)(%w+)[^>]*>") do
    if closing == "" then
      open[#open + 1] = tag
      found[tag] = (found[tag] or 0) + 1
      hash = (hash * 31 + #tag * #open + tag:byte()) % 1000000007
    elseif table.remove(open) ~= tag then
      error("unbalanced " .. tag)
    end
  end
  if #open > 0 or html:find("**", 1, true) then error("markup left over") end
end

local names = {}
for tag, number in pairs(expected) do
  if (found[tag] or 0) ~= number then error("wrong number of " .. tag) end
  names[#names + 1] = tag
end
table.sort(names)
for i, tag in ipairs(names) do names[i] = tag .. "=" .. expected[tag] end
print(table.concat(names, " "))
print(format("%d sections, %d entries, %d bytes, hash %d", sections, entries, bytes, hash))
print(inline("a `*b*` **c** [d](e) <f>"))
